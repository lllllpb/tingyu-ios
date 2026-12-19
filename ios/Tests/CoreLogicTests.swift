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

    func testErrorDebounceIsPerGeneration() {
        let t0 = Date(timeIntervalSince1970: 1000)
        // 同代 4s 内重复错误被去抖（边界 3.99s 仍去抖，4.0s 放行）
        XCTAssertTrue(RetryPolicy.shouldDebounceError(lastErrorAt: t0, lastErrorGeneration: 3, generation: 3, now: t0.addingTimeInterval(1.5)))
        XCTAssertTrue(RetryPolicy.shouldDebounceError(lastErrorAt: t0, lastErrorGeneration: 3, generation: 3, now: t0.addingTimeInterval(3.99)))
        XCTAssertFalse(RetryPolicy.shouldDebounceError(lastErrorAt: t0, lastErrorGeneration: 3, generation: 3, now: t0.addingTimeInterval(4.0)))
        // 跨 generation 立即放行：新失败不能被上一代去抖吞掉
        XCTAssertFalse(RetryPolicy.shouldDebounceError(lastErrorAt: t0, lastErrorGeneration: 3, generation: 4, now: t0.addingTimeInterval(0.1)))
        // 尚未记录过错误
        XCTAssertFalse(RetryPolicy.shouldDebounceError(lastErrorAt: .distantPast, lastErrorGeneration: -1, generation: 1, now: t0))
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
        XCTAssertEqual(AudioExt.all.count, 56)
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

    func testQuarkDownloadUASeparateFromListAnd23018NotSuccess() {
        // 移动 UA 在 ≥50MiB 文件被 23018 拦截；仅 /file/download 改用 PC 客户端 UA
        XCTAssertTrue(TingShuHTTP.quarkDownloadUserAgent.contains("quark-cloud-drive/2.5.20"))
        XCTAssertTrue(TingShuHTTP.userAgent.contains("Mobile"))
        XCTAssertNotEqual(TingShuHTTP.quarkDownloadUserAgent, TingShuHTTP.userAgent)
        XCTAssertEqual(QuarkClient.downloadUserAgent, TingShuHTTP.quarkDownloadUserAgent)
        let headers = QuarkClient.downloadHeaders(cookie: "a=1; b=2")
        XCTAssertEqual(headers["User-Agent"], TingShuHTTP.quarkDownloadUserAgent)
        XCTAssertEqual(headers["Referer"], TingShuHTTP.quarkReferer)
        XCTAssertEqual(headers["Cookie"], "a=1; b=2")
        // 23018 响应必须判业务失败（sendChecked 抛错，不进解析缓存）
        let body = Data("{\"status\":400,\"code\":23018,\"message\":\"download file size limit\"}".utf8)
        XCTAssertFalse(QuarkParsing.isBusinessSuccess(body))
        XCTAssertEqual(QuarkParsing.message(body), "download file size limit")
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

    // MARK: - 阶段 A：音频载荷校验 / 坏缓存清理 / 诊断格式 / 代理线协议

    func testAudioMagicRecognizesContainersAndRejectsJSONHTML() {
        let id3 = Data([0x49, 0x44, 0x33, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFB])
        XCTAssertEqual(AudioMagic.sniff(id3), .mp3)
        XCTAssertTrue(AudioMagic.isLikelyAudio(id3))

        let mpegFrame = Data([0xFF, 0xFB, 0x90, 0x64, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(AudioMagic.sniff(mpegFrame), .mp3)
        let adts = Data([0xFF, 0xF1, 0x50, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(AudioMagic.sniff(adts), .aac)

        let ftyp = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20])
        XCTAssertEqual(AudioMagic.sniff(ftyp), .mp4)

        var riff = Data("RIFF".utf8)
        riff.append(contentsOf: [0, 0, 0, 0])
        riff.append(Data("WAVE".utf8))
        XCTAssertEqual(AudioMagic.sniff(riff), .wav)
        XCTAssertEqual(AudioMagic.sniff(Data("fLaC".utf8) + Data(repeating: 0, count: 8)), .flac)
        XCTAssertEqual(AudioMagic.sniff(Data("OggS".utf8) + Data(repeating: 0, count: 8)), .ogg)

        let json = Data("{\"status\":401,\"code\":31004,\"message\":\"st invalid\"}".utf8)
        XCTAssertNil(AudioMagic.sniff(json))
        XCTAssertFalse(AudioMagic.isLikelyAudio(json))
        let html = Data("<!DOCTYPE html><html><body>error</body></html>".utf8)
        XCTAssertFalse(AudioMagic.isLikelyAudio(html))
        XCTAssertFalse(AudioMagic.isLikelyAudio(Data([0x49, 0x44])))
    }

    func testAudioResponsePolicyContentTypeAndRangeHelpers() {
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("audio/mpeg"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("audio/mp4; charset=binary"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("application/octet-stream"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType(nil))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType(""))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("text/plain"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("text/html; charset=utf-8"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("application/json;charset=UTF-8"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("application/xml"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("image/jpeg"))

        XCTAssertTrue(AudioResponsePolicy.shouldReresolve(status: 401))
        XCTAssertTrue(AudioResponsePolicy.shouldReresolve(status: 403))
        XCTAssertTrue(AudioResponsePolicy.shouldReresolve(status: 404))
        XCTAssertFalse(AudioResponsePolicy.shouldReresolve(status: 400))
        XCTAssertFalse(AudioResponsePolicy.shouldReresolve(status: 500))

        // 206 Content-Range 起点校验
        XCTAssertTrue(AudioResponsePolicy.contentRangeStartMismatch(contentRange: "bytes 100-199/1000", expectedStart: 200))
        XCTAssertFalse(AudioResponsePolicy.contentRangeStartMismatch(contentRange: "bytes 200-299/1000", expectedStart: 200))
        XCTAssertFalse(AudioResponsePolicy.contentRangeStartMismatch(contentRange: "bytes */1000", expectedStart: 200))
        XCTAssertFalse(AudioResponsePolicy.contentRangeStartMismatch(contentRange: nil, expectedStart: 200))
    }

    func testRedirectHeadersPreserveCookieStripAuthCrossHost() {
        let original = [
            "Cookie": "k=v",
            "Referer": "https://pan.quark.cn/",
            "User-Agent": "UA",
            "Authorization": "Basic abc",
            "Host": "a.example",
            "Content-Length": "10"
        ]
        let same = AudioResponsePolicy.redirectHeaders(from: original, fromHost: "cdn.example.com", toHost: "CDN.example.com")
        XCTAssertEqual(same["Cookie"], "k=v")
        XCTAssertEqual(same["Authorization"], "Basic abc")
        XCTAssertNil(same["Host"])
        XCTAssertNil(same["Content-Length"])
        XCTAssertEqual(same["Referer"], "https://pan.quark.cn/")

        let cross = AudioResponsePolicy.redirectHeaders(from: original, fromHost: "pan.example.com", toHost: "cdn.example.net")
        XCTAssertEqual(cross["Cookie"], "k=v")
        XCTAssertEqual(cross["User-Agent"], "UA")
        XCTAssertNil(cross["Authorization"])
    }

    func testQuarkProbeVerdictRejectsJSONAndInvalidCookie() {
        let head = Data([0x49, 0x44, 0x33, 0x04, 0, 0, 0, 0, 0, 0, 0xFF, 0xFB])
        XCTAssertEqual(QuarkClient.probeVerdict(status: 200, contentType: "audio/mpeg", head: head), .ok)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 206, contentType: "application/octet-stream", head: head), .ok)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 401, contentType: nil, head: Data()), .invalidCookie)
        // CDN 403 归为失败（测活备注），只有 API 401/403/require_login 才判 Cookie 失效
        XCTAssertEqual(QuarkClient.probeVerdict(status: 403, contentType: nil, head: Data()), .failed(403))
        XCTAssertEqual(QuarkClient.probeVerdict(status: 200, contentType: "application/json", head: Data("{\"status\":401}".utf8)), .notAudio)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 200, contentType: "audio/mpeg", head: Data("{\"status\":401}".utf8)), .notAudio)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 500, contentType: nil, head: Data()), .failed(500))
    }

    func testProbe403SoftNoteDoesNotInvalidateCookie() {
        XCTAssertEqual(QuarkClient.probeVerdict(status: 403, contentType: "application/json", head: Data()), .failed(403))
        XCTAssertEqual(QuarkClient.probeVerdict(status: 401, contentType: nil, head: Data()), .invalidCookie)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 412, contentType: nil, head: Data()), .failed(412))
        XCTAssertEqual(QuarkClient.probeNote(for: .failed(403), status: 403), "下载探活 status=403")
        XCTAssertEqual(QuarkClient.probeNote(for: .failed(412), status: 412), "下载探活 status=412")
        XCTAssertEqual(QuarkClient.probeNote(for: .invalidCookie, status: 401), "下载探活 status=401")
        XCTAssertEqual(QuarkClient.probeNote(for: .notAudio, status: 200), "直链返回非音频内容")
        XCTAssertNil(QuarkClient.probeNote(for: .ok, status: 206))
    }

    /// 阶段 A P0 回归：探活改 Range: bytes=0-63 后，64B 正常音频必须放行；<4B 截断响应不得误杀。
    func testQuarkProbeVerdictAccepts64ByteAudioAndShortHead() {
        let m4a = Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20] + Array(repeating: 0x00, count: 52))
        XCTAssertEqual(m4a.count, 64)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 206, contentType: "audio/mp4", head: m4a), .ok)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 200, contentType: "audio/mp4", head: m4a), .ok)
        // <4 字节无法判定容器：放行，交给播放期缓存泵校验
        XCTAssertEqual(QuarkClient.probeVerdict(status: 206, contentType: "application/octet-stream", head: Data([0x49, 0x44])), .ok)
        XCTAssertEqual(QuarkClient.probeVerdict(status: 206, contentType: nil, head: Data()), .ok)
        // ≥4 字节且非音频仍必须拒收
        XCTAssertEqual(QuarkClient.probeVerdict(status: 200, contentType: "audio/mpeg", head: Data("<html>".utf8)), .notAudio)
    }

    func testAudioMagicEBMLHeaderAndRejectsAsciiEBML() {
        XCTAssertEqual(AudioMagic.sniff(Data([0x1A, 0x45, 0xDF, 0xA3])), .mkv)
        XCTAssertNil(AudioMagic.sniff(Data("EBML".utf8)))
    }

    func testSanitizeCorruptAudioCacheRemovesJSONAndTinyFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = AudioCacheManager(root: root)

        // 1) 47 字节 JSON 坏体（曾被当音频缓存并标记完成）
        let badKey = AudioCacheManager.cacheKey(title: "第1集", sub: "书")
        try Data("{\"status\":401,\"message\":\"require_login\"}".utf8).write(to: cache.audioFile(key: badKey))
        cache.storeSize(47, key: badKey)
        XCTAssertTrue(cache.sanitizeAudioCache(key: badKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.audioFile(key: badKey).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.sizeFile(key: badKey).path))

        // 2) < 1KB 的小文件也判坏
        let tinyKey = AudioCacheManager.cacheKey(title: "第2集", sub: "书")
        try Data(repeating: 0x11, count: 500).write(to: cache.audioFile(key: tinyKey))
        XCTAssertTrue(cache.sanitizeAudioCache(key: tinyKey))

        // 3) 合法音频头 + ≥1KB 保留
        let goodKey = AudioCacheManager.cacheKey(title: "第3集", sub: "书")
        var good = Data([0x49, 0x44, 0x33, 0x04])
        good.append(Data(repeating: 0x55, count: 2000))
        try good.write(to: cache.audioFile(key: goodKey))
        XCTAssertFalse(cache.sanitizeAudioCache(key: goodKey))
        XCTAssertTrue(FileManager.default.fileExists(atPath: cache.audioFile(key: goodKey).path))

        // 4) 批量扫描把另一个坏体也清掉
        let bad2 = AudioCacheManager.cacheKey(title: "第4集", sub: "书")
        try Data("<html>bad gateway</html>".utf8).write(to: cache.audioFile(key: bad2))
        XCTAssertEqual(cache.sanitizeCorruptAudio(), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.audioFile(key: bad2).path))

        // 5) AudioCacheSession 冷启动自检：坏缓存不进入 cacheEnd/totalSize
        try Data("{\"status\":401}".utf8).write(to: cache.audioFile(key: badKey))
        cache.storeSize(14, key: badKey)
        let session = AudioCacheSession(key: badKey, cache: cache, quark: QuarkClient(), log: DiagnosticLog())
        let snap = session.snapshot()
        XCTAssertEqual(snap.cacheEnd, 0)
        XCTAssertEqual(snap.totalSize, -1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.audioFile(key: badKey).path))
    }

    func testDiagnosticFormatDescribesUnderlyingError() {
        let underlying = NSError(domain: "NSURLErrorDomain", code: -1008, userInfo: [NSLocalizedDescriptionKey: "resource unavailable"])
        let error = NSError(domain: "AVFoundationErrorDomain", code: -11828, userInfo: [NSUnderlyingErrorKey: underlying, NSLocalizedDescriptionKey: "Cannot Open"])
        let text = DiagnosticFormat.describe(error)
        XCTAssertTrue(text.contains("domain=AVFoundationErrorDomain"))
        XCTAssertTrue(text.contains("code=-11828"))
        XCTAssertTrue(text.contains("underlying=NSURLErrorDomain:-1008"))
        XCTAssertTrue(text.contains("desc=Cannot Open"))
        XCTAssertEqual(DiagnosticFormat.describe(nil), "error=nil")
        XCTAssertEqual(DiagnosticFormat.host(URL(string: "http://127.0.0.1:8080/s/abc?token=secret")), "127.0.0.1")
    }

    func testProxyWireRangePassthroughAndCloseHeader() {
        let head = "GET /s/abc123 HTTP/1.1\r\nHost: 127.0.0.1\r\nRange: bytes=0-1\r\nAccept:*/*\r\n\r\n"
        let req = ProxyWire.parseRequest(head)
        XCTAssertEqual(req?.method, "GET")
        XCTAssertEqual(req?.rangeStart, 0)
        XCTAssertEqual(req?.rangeEnd, 1)
        XCTAssertEqual(ProxyWire.passthroughRange(req!), "bytes=0-1")

        let suffix = "GET /s/a.b.flac HTTP/1.1\r\nRange: bytes=-500\r\n\r\n"
        XCTAssertEqual(ProxyWire.passthroughRange(ProxyWire.parseRequest(suffix)!), "bytes=-500")

        let noRange = ProxyWire.parseRequest("GET /s/a.mp3 HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
        XCTAssertNil(ProxyWire.passthroughRange(noRange!))
        XCTAssertNil(ProxyWire.parseRequest("nonsense"))

        // 响应发完走 Connection: close + finalMessage（FIN）优雅收尾，而不是直接 RST
        let header = ProxyWire.headerText(status: "206 Partial Content", headers: [
            ("Content-Type", "audio/mpeg"),
            ("Content-Range", "bytes 0-1/1000")
        ])
        XCTAssertTrue(header.hasPrefix("HTTP/1.1 206 Partial Content\r\n"))
        XCTAssertTrue(header.contains("Content-Range: bytes 0-1/1000\r\n"))
        XCTAssertTrue(header.hasSuffix("Connection: close\r\n\r\n"))

        XCTAssertEqual(ProxyWire.contentType(for: "mp3"), "audio/mpeg")
        XCTAssertEqual(ProxyWire.contentType(for: "M4B"), "audio/mp4")
        XCTAssertEqual(ProxyWire.preferredContentType(upstream: "audio/mpeg", ext: "m4b"), "audio/mpeg")
        XCTAssertEqual(ProxyWire.preferredContentType(upstream: nil, ext: "m4b"), "audio/mp4")
        XCTAssertEqual(ProxyWire.preferredContentType(upstream: "  ", ext: "flac"), "audio/flac")
    }

    func testShouldDirectFetchSkipsSequentialWaitForRandomAccess() {
        // 顺序读：紧贴泵尾，继续等缓存
        XCTAssertFalse(ProxyWire.shouldDirectFetch(cursor: 0, cacheEnd: 0, finished: false))
        XCTAssertFalse(ProxyWire.shouldDirectFetch(cursor: 400 * 1024, cacheEnd: 0, finished: false))
        // A10：跨区随机读（>512KB 缺口，如 M4B 尾部 moov）→ 直接直取，不傻等 30s
        XCTAssertTrue(ProxyWire.shouldDirectFetch(cursor: 900 * 1024, cacheEnd: 0, finished: false))
        XCTAssertTrue(ProxyWire.shouldDirectFetch(cursor: 5_000_000, cacheEnd: 1_000_000, finished: false))
        // 泵已结束但未覆盖（失败/截断）→ 直接直取
        XCTAssertTrue(ProxyWire.shouldDirectFetch(cursor: 100, cacheEnd: 100, finished: true))
        // 泵正常结束且已覆盖该偏移（finished 时 cursor < cacheEnd）→ 走缓存读取
        XCTAssertFalse(ProxyWire.shouldDirectFetch(cursor: 100, cacheEnd: 1000, finished: true))
    }

    // MARK: - 阶段 B：书库扫描 / 书名清洗 / 四级封面链 / 迁移

    private final class FakeListing: DirectoryListing {
        var tree: [String: [MediaItem]]
        var calls: [String] = []
        init(tree: [String: [MediaItem]]) { self.tree = tree }
        func list(source: Source, dirId: String) async throws -> [MediaItem] {
            calls.append(dirId)
            return tree[dirId] ?? []
        }
    }

    private final class ProviderProbe: @unchecked Sendable {
        var directoryCalls = 0
        var ximalayaCalls = 0
        var missevanCalls = 0
        var qingtingCalls = 0
        var wereadCalls = 0
        var doubanCalls = 0
        var podcastCalls = 0
        var baikeCalls = 0
        var sogouCalls = 0
        var bingCalls = 0
        var queries: [String] = []
        var directoryURL: String?
        var ximalayaHit: AudiobookHit?
        var missevanHit: AudiobookHit?
        var qingtingHit: AudiobookHit?
        var wereadHit: AudiobookHit?
        var doubanHit: AudiobookHit?
        var podcastHit: AudiobookHit?
        var baikeHit: BaikeHit?
        var sogou: [String] = []
        var bing: [String] = []
    }

    private func makeCoverScraper(_ probe: ProviderProbe) -> CoverScraper {
        CoverScraper(
            directoryProvider: { [probe] _ in
                probe.directoryCalls += 1
                return probe.directoryURL
            },
            ximalayaLookup: { [probe] _ in
                probe.ximalayaCalls += 1
                return probe.ximalayaHit
            },
            missevanLookup: { [probe] _ in
                probe.missevanCalls += 1
                return probe.missevanHit
            },
            qingtingLookup: { [probe] _ in
                probe.qingtingCalls += 1
                return probe.qingtingHit
            },
            wereadLookup: { [probe] _ in
                probe.wereadCalls += 1
                return probe.wereadHit
            },
            doubanLookup: { [probe] _ in
                probe.doubanCalls += 1
                return probe.doubanHit
            },
            podcastLookup: { [probe] _ in
                probe.podcastCalls += 1
                return probe.podcastHit
            },
            baikeLookup: { [probe] _ in
                probe.baikeCalls += 1
                return probe.baikeHit
            },
            sogouSearch: { [probe] q in
                probe.sogouCalls += 1
                probe.queries.append("sogou:\(q)")
                return probe.sogou
            },
            bingSearch: { [probe] q in
                probe.bingCalls += 1
                probe.queries.append("bing:\(q)")
                return probe.bing
            }
        )
    }

    func testLibraryScannerFindsNestedLeafBooksAndIgnoresJunk() async {
        let rootItems: [MediaItem] = [
            MediaItem(id: "d-yinshu", name: "音书", dir: true),
            MediaItem(id: "d-eadir", name: "@eaDir", dir: true),
            MediaItem(id: "d-hidden", name: ".hidden", dir: true),
            MediaItem(id: "d-covers", name: "Covers", dir: true),
            MediaItem(id: "d-mac", name: "__MACOSX", dir: true),
            MediaItem(id: "d-thumbs", name: "Thumbs", dir: true),
            MediaItem(id: "d-second", name: "第二本书", dir: true)
        ]
        let yinshuItems = [MediaItem(id: "d-yousheng", name: "有声", dir: true)]
        let youshengItems = [MediaItem(id: "d-nv", name: "我的26岁女房客", dir: true)]
        var nvItems: [MediaItem] = (1...10).map { MediaItem(id: "f\($0)", name: "第\($0)集.mp3", dir: false, size: 1000, ext: "mp3") }
        nvItems.append(MediaItem(id: "img-cover", name: "cover.jpg", dir: false, ext: "jpg"))
        nvItems.append(MediaItem(id: "readme", name: "说明.txt", dir: false, ext: "txt"))
        let secondItems: [MediaItem] = [
            MediaItem(id: "b1", name: "01.m4b", dir: false, size: 500, ext: "m4b"),
            MediaItem(id: "b2", name: "02.m4b", dir: false, size: 500, ext: "m4b"),
            MediaItem(id: "img-folder", name: "folder.png", dir: false, ext: "png")
        ]
        let listing = FakeListing(tree: [
            "": rootItems,
            "d-yinshu": yinshuItems,
            "d-yousheng": youshengItems,
            "d-nv": nvItems,
            "d-second": secondItems,
            "d-eadir": [MediaItem(id: "x", name: "x.mp3", dir: false, ext: "mp3")],
            "d-hidden": [MediaItem(id: "y", name: "y.mp3", dir: false, ext: "mp3")],
            "d-covers": [MediaItem(id: "z", name: "z.mp3", dir: false, ext: "mp3")],
            "d-mac": [MediaItem(id: "m", name: "m.mp3", dir: false, ext: "mp3")],
            "d-thumbs": [MediaItem(id: "t", name: "t.mp3", dir: false, ext: "mp3")]
        ])
        let source = Source(id: "s1", type: .webdav, name: "我的 WebDAV")
        let root = LibraryRoot(id: "r1", sourceId: "s1", dirId: "", dirPath: "", displayName: "书库")
        var lastProgress: ScanProgress?
        let result = await LibraryScanner(listing: listing).scan(root: root, source: source, progress: { lastProgress = $0 })

        XCTAssertEqual(result.books.count, 2)
        XCTAssertFalse(listing.calls.contains("d-eadir"))
        XCTAssertFalse(listing.calls.contains("d-hidden"))
        XCTAssertFalse(listing.calls.contains("d-covers"))
        XCTAssertFalse(listing.calls.contains("d-mac"))
        XCTAssertFalse(listing.calls.contains("d-thumbs"))

        let nv = result.books.first { $0.folderName == "我的26岁女房客" }
        XCTAssertNotNil(nv)
        XCTAssertEqual(nv?.title, "我的26岁女房客")
        XCTAssertEqual(nv?.trackCount, 10)
        XCTAssertEqual(nv?.totalSize, 10000)
        XCTAssertEqual(nv?.coverItemId, "img-cover")
        XCTAssertEqual(nv?.sourceId, "s1")
        XCTAssertEqual(nv?.rootId, "r1")
        XCTAssertEqual(nv?.dirId, "d-nv")
        XCTAssertTrue(nv?.dirPath.hasSuffix("书库/音书/有声/我的26岁女房客") == true)
        if let nv { XCTAssertEqual(result.coverItems[nv.id]?.id, "img-cover") }

        let second = result.books.first { $0.folderName == "第二本书" }
        XCTAssertEqual(second?.trackCount, 2)
        XCTAssertEqual(second?.coverItemId, "img-folder")
        XCTAssertEqual(result.scannedDirs, 5)
        XCTAssertEqual(lastProgress?.scannedDirs, 5)
        XCTAssertEqual(lastProgress?.foundBooks, 1)
    }

    func testLibraryScannerMaxDepthCycleAndCancellation() async {
        let source = Source(id: "s1", type: .webdav, name: "源")
        let deep = FakeListing(tree: [
            "": [MediaItem(id: "a", name: "a", dir: true)],
            "a": [MediaItem(id: "b", name: "b", dir: true)],
            "b": [MediaItem(id: "c", name: "c", dir: true)],
            "c": [MediaItem(id: "d", name: "d", dir: true)],
            "d": [MediaItem(id: "leaf1", name: "1.mp3", dir: false, ext: "mp3")]
        ])
        let shallow = await LibraryScanner(listing: deep).scan(
            root: LibraryRoot(id: "r", sourceId: "s1", dirId: "", displayName: "书库", maxDepth: 2),
            source: source
        )
        XCTAssertEqual(shallow.scannedDirs, 3)
        XCTAssertTrue(shallow.books.isEmpty)

        let cyclic = FakeListing(tree: [
            "": [MediaItem(id: "a", name: "a", dir: true)],
            "a": [MediaItem(id: "", name: "回根", dir: true), MediaItem(id: "a", name: "自环", dir: true)]
        ])
        let cycleResult = await LibraryScanner(listing: cyclic).scan(
            root: LibraryRoot(id: "r", sourceId: "s1", dirId: "", displayName: "书库", maxDepth: 8),
            source: source
        )
        XCTAssertEqual(cycleResult.scannedDirs, 2)
        XCTAssertEqual(cyclic.calls.filter { $0.isEmpty }.count, 1)

        // 协作取消：首次 list 返回前取消当前任务 → 本轮立即收尾，不继续下钻
        final class CancellingListing: DirectoryListing {
            var calls = 0
            func list(source: Source, dirId: String) async throws -> [MediaItem] {
                calls += 1
                withUnsafeCurrentTask { $0?.cancel() }
                return [
                    MediaItem(id: "a", name: "a", dir: true),
                    MediaItem(id: "x", name: "x.mp3", dir: false, ext: "mp3")
                ]
            }
        }
        let cancelling = CancellingListing()
        let cancelled = await LibraryScanner(listing: cancelling).scan(
            root: LibraryRoot(id: "r", sourceId: "s1", dirId: "", displayName: "书库"),
            source: source
        )
        XCTAssertEqual(cancelling.calls, 1)
        XCTAssertEqual(cancelled.scannedDirs, 1)
        XCTAssertTrue(cancelled.books.isEmpty)
    }

    func testLibraryScannerMergePreservesScrapedAndLocked() {
        let scannedA = Book(sourceId: "s1", rootId: "r1", dirId: "d1", dirPath: "新路径/书A", folderName: "书A", title: "书A", coverItemId: "new-cover", trackCount: 12, totalSize: 1200, discoveredAt: 999, scrapedAt: 0)
        let scannedB = Book(sourceId: "s1", rootId: "r1", dirId: "d2", dirPath: "新路径/书B", folderName: "书B", title: "书B", trackCount: 5, totalSize: 500, discoveredAt: 999, scrapedAt: 0)
        let oldLocked = Book(id: "s1|d1", sourceId: "s1", rootId: "r1", dirId: "d1", dirPath: "旧路径", folderName: "书A", title: "手动改名", author: "作者甲", desc: "简介", coverURL: "file:///locked.jpg", coverSource: .directory, coverItemId: "old-cover", trackCount: 8, totalSize: 800, discoveredAt: 100, scrapedAt: 200, coverLocked: true)
        let oldScraped = Book(id: "s1|d2", sourceId: "s1", rootId: "r1", dirId: "d2", dirPath: "旧路径/书B", folderName: "书B", title: "百科书名", author: "作者乙", desc: "乙简介", coverURL: "https://img/b.jpg", coverSource: .baike, trackCount: 3, totalSize: 300, discoveredAt: 150, scrapedAt: 250, coverLocked: false)
        let orphan = Book(id: "s1|gone", sourceId: "s1", rootId: "r1", dirId: "gone", folderName: "已删除", title: "已删除")
        let otherRoot = Book(id: "s1|other", sourceId: "s1", rootId: "r2", dirId: "other", folderName: "别的书库", title: "别的书库")

        let merged = LibraryScanner.merge(scanned: [scannedA, scannedB], existing: [oldLocked, oldScraped, orphan, otherRoot], rootId: "r1")
        XCTAssertNil(merged.first { $0.id == "s1|gone" })
        XCTAssertNotNil(merged.first { $0.id == "s1|other" })
        let a = merged.first { $0.id == "s1|d1" }
        XCTAssertEqual(a?.title, "手动改名")
        XCTAssertEqual(a?.author, "作者甲")
        XCTAssertEqual(a?.coverURL, "file:///locked.jpg")
        XCTAssertEqual(a?.coverSource, .directory)
        XCTAssertEqual(a?.coverItemId, "old-cover")
        XCTAssertEqual(a?.coverLocked, true)
        XCTAssertEqual(a?.trackCount, 12)
        XCTAssertEqual(a?.totalSize, 1200)
        XCTAssertEqual(a?.dirPath, "新路径/书A")
        XCTAssertEqual(a?.discoveredAt, 100)
        let b = merged.first { $0.id == "s1|d2" }
        XCTAssertEqual(b?.title, "百科书名")
        XCTAssertEqual(b?.author, "作者乙")
        XCTAssertEqual(b?.coverURL, "https://img/b.jpg")
        XCTAssertEqual(b?.coverSource, .baike)
        XCTAssertEqual(b?.trackCount, 5)
        XCTAssertEqual(b?.dirPath, "新路径/书B")
        XCTAssertEqual(b?.scrapedAt, 250)
    }

    func testCleanBookTitleStripsNoiseTags() {
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("我的26岁女房客"), "我的26岁女房客")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("[完结]我的26岁女房客（播讲：小航）"), "我的26岁女房客")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("《盗墓笔记》1-500集 MP3"), "盗墓笔记")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("【多人有声剧】三体 全1200回 FLAC 无损"), "三体")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("第1-300集 凡人修仙传"), "凡人修仙传")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("诡秘之主 128k"), "诡秘之主")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("我在精神病院学斩神（精校版）"), "我在精神病院学斩神")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("庆余年 第1-300集（有声书）"), "庆余年")
    }

    func testCoverScraperFourLevelFallbackOrder() async {
        let book = Book(sourceId: "s1", dirId: "d1", folderName: "我的26岁女房客", title: "我的26岁女房客")

        let p1 = ProviderProbe()
        p1.directoryURL = "file:///tmp/local-cover.img"
        let o1 = await makeCoverScraper(p1).scrape(book: book)
        XCTAssertEqual(o1.coverSource, .directory)
        XCTAssertEqual(o1.coverURL, "file:///tmp/local-cover.img")
        XCTAssertEqual(p1.directoryCalls, 1)
        // 阶段 C：目录封面命中后仍继续补刮文本元数据（缺 author → 微信读书 → 百度百科）
        XCTAssertEqual(p1.ximalayaCalls, 1)
        XCTAssertEqual(p1.qingtingCalls, 1)
        XCTAssertEqual(p1.wereadCalls, 1)
        XCTAssertEqual(p1.baikeCalls, 1)
        XCTAssertEqual(p1.sogouCalls, 0)
        XCTAssertEqual(p1.bingCalls, 0)

        let p2 = ProviderProbe()
        p2.baikeHit = BaikeHit(
            result: ScrapeResult(title: "我的26岁女房客", author: "作者", desc: "简介", cover: "https://baike.example.com/c.jpg", url: "https://baike/x"),
            query: "我的26岁女房客"
        )
        let o2 = await makeCoverScraper(p2).scrape(book: book)
        XCTAssertEqual(o2.coverSource, .baike)
        XCTAssertEqual(o2.coverURL, "https://baike.example.com/c.jpg")
        XCTAssertEqual(o2.title, "我的26岁女房客")
        XCTAssertEqual(o2.author, "作者")
        XCTAssertEqual(o2.desc, "简介")
        XCTAssertTrue(o2.baikeHit)
        XCTAssertEqual(p2.sogouCalls, 0)
        XCTAssertEqual(p2.bingCalls, 0)

        let p3 = ProviderProbe()
        p3.baikeHit = BaikeHit(result: ScrapeResult(title: "百科书名", author: "作者丙", desc: "简介丙", cover: "", url: ""), query: "我的26岁女房客")
        p3.sogou = []
        p3.bing = ["https://img.example.com/cover.jpg"]
        let o3 = await makeCoverScraper(p3).scrape(book: book)
        XCTAssertEqual(o3.coverSource, .bing)
        XCTAssertEqual(o3.coverURL, "https://img.example.com/cover.jpg")
        XCTAssertEqual(o3.title, "百科书名")
        XCTAssertEqual(o3.author, "作者丙")
        XCTAssertEqual(p3.sogouCalls, 1)
        XCTAssertEqual(p3.bingCalls, 1)
        XCTAssertTrue(p3.queries.first?.contains("小说封面") == true)

        let p3b = ProviderProbe()
        p3b.sogou = ["https://pic.example.com/s.jpg"]
        let o3b = await makeCoverScraper(p3b).scrape(book: book)
        XCTAssertEqual(o3b.coverSource, .sogou)
        XCTAssertEqual(p3b.sogouCalls, 1)
        XCTAssertEqual(p3b.bingCalls, 0)

        let p4 = ProviderProbe()
        let o4 = await makeCoverScraper(p4).scrape(book: book)
        XCTAssertEqual(o4.coverSource, .vector)
        XCTAssertEqual(o4.coverURL, "")
        XCTAssertFalse(o4.baikeHit)

        var locked = book
        locked.coverLocked = true
        locked.title = "锁定书名"
        locked.coverURL = "https://locked/c.jpg"
        locked.coverSource = .baike
        let p5 = ProviderProbe()
        p5.directoryURL = "file:///should-not-use.img"
        let o5 = await makeCoverScraper(p5).scrape(book: locked)
        XCTAssertEqual(o5.coverURL, "https://locked/c.jpg")
        XCTAssertEqual(o5.coverSource, .baike)
        XCTAssertEqual(o5.title, "锁定书名")
        XCTAssertEqual(p5.directoryCalls, 0)
        XCTAssertEqual(p5.baikeCalls, 0)
        XCTAssertEqual(p5.sogouCalls, 0)
        XCTAssertEqual(p5.bingCalls, 0)
    }

    func testCoverScraperParsesSogouAndBingImages() {
        let sogouJSON = #"{"data":{"items":[{"picUrl":"https:\/\/img01.sogoucdn.com\/a\/book.jpg","thumbUrl":"\/\/img02.sogoucdn.com\/thumb.png"},{"picUrl":"https://pic.example.com/favicon.ico"}]}}"#
        let sogou = CoverScraper.parseSogouImages(Data(sogouJSON.utf8))
        XCTAssertEqual(sogou.first, "https://img01.sogoucdn.com/a/book.jpg")
        XCTAssertTrue(sogou.contains("https://img02.sogoucdn.com/thumb.png"))
        XCTAssertFalse(sogou.contains { $0.contains("favicon") })

        let bingHTML = #"<a m="{"murl&quot;:&quot;https://tse1.mm.bing.net/th?id=OIP.abc&amp;pid=Api&quot;}"></a><media:content url="https://tse2.mm.bing.net/x.jpg"/>"#
        let bing = CoverScraper.parseBingImages(Data(bingHTML.utf8))
        XCTAssertEqual(bing.first, "https://tse1.mm.bing.net/th?id=OIP.abc&pid=Api")
        XCTAssertTrue(bing.contains("https://tse2.mm.bing.net/x.jpg"))

        let raw = [
            "javascript:alert(1)",
            "data:image/png;base64,xxx",
            "ftp://x/a.jpg",
            "https://x.com/logo.png",
            "https://x.com/a.svg",
            "https://x.com/b.gif",
            "https://x.com/ok.JPG?x=1",
            "//cdn.x.com/c.webp",
            "https://x.com/ok.JPG?x=1"
        ]
        let clean = CoverScraper.sanitizeImageURLs(raw)
        XCTAssertEqual(clean, ["https://x.com/ok.JPG?x=1", "https://cdn.x.com/c.webp"])
        XCTAssertTrue(CoverScraper.parseSogouImages(Data()).isEmpty)
        XCTAssertTrue(CoverScraper.parseBingImages(Data("not html".utf8)).isEmpty)
        XCTAssertTrue(CoverScraper.isValidCoverURL("file:///tmp/a.img"))
        XCTAssertFalse(CoverScraper.isValidRemoteURL("file:///tmp/a.img"))
    }

    func testLibraryMigrationFromMetaSkipsFailedAndMapsCoverSource() {
        let sources = [Source(id: "s1", type: .webdav, name: "源1")]
        var m1 = AlbumMeta(srcId: "s1", srcName: "源1", id: "d1", path: "音书/书1", name: "书1")
        m1.title = "书1标题"
        m1.author = "作者1"
        m1.cover = "http://x/c.jpg"
        m1.coverFrom = "folder"
        m1.at = 1000
        var m2 = AlbumMeta(srcId: "s1", srcName: "源1", id: "d2", path: "音书/书2", name: "书2")
        m2.title = "书2标题"
        m2.cover = "http://x/c2.jpg"
        m2.at = 2000
        var m3 = AlbumMeta(srcId: "s1", srcName: "源1", id: "d3", path: "音书/书3", name: "书3")
        m3.failed = true
        m3.at = 3000
        var m4 = AlbumMeta(srcId: "s-gone", srcName: "旧源", id: "d4", path: "", name: "书4")
        m4.at = 4000
        var m5 = AlbumMeta(srcId: "s1", srcName: "源1", id: "d5", path: "", name: "书5")
        m5.at = 500
        let meta = ["s1|d1": m1, "s1|d2": m2, "s1|d3": m3, "s-gone|d4": m4, "s1|d5": m5]
        let books = LibraryMigration.booksFromMeta(meta, sources: sources, now: 9999)
        XCTAssertEqual(books.count, 3)
        let b1 = books.first { $0.id == "s1|d1" }
        XCTAssertEqual(b1?.title, "书1标题")
        XCTAssertEqual(b1?.author, "作者1")
        XCTAssertEqual(b1?.coverSource, .directory)
        XCTAssertEqual(b1?.coverURL, "http://x/c.jpg")
        XCTAssertEqual(b1?.rootId, "")
        XCTAssertEqual(b1?.scrapedAt, 1000)
        XCTAssertEqual(books.first { $0.id == "s1|d2" }?.coverSource, .baike)
        XCTAssertEqual(books.first { $0.id == "s1|d5" }?.coverSource, .vector)
        XCTAssertNil(books.first { $0.id == "s1|d3" })
        XCTAssertNil(books.first { $0.id == "s-gone|d4" })
        XCTAssertEqual(books.map { $0.id }, ["s1|d2", "s1|d1", "s1|d5"])

        XCTAssertEqual(Book.makeId(sourceId: "s1", dirId: "d1"), AlbumMeta.key(srcId: "s1", id: "d1"))
        XCTAssertEqual(LibraryRoot.normalizedDirId(""), "")
        XCTAssertEqual(LibraryRoot.normalizedDirId("0"), "")
        XCTAssertEqual(LibraryRoot.normalizedDirId("/"), "")
        XCTAssertEqual(LibraryRoot.makeId(sourceId: "s1", dirId: "/"), LibraryRoot.makeId(sourceId: "s1", dirId: ""))
    }

    func testLibraryPersistenceRoundTrip() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-lib-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = PersistenceStore(root: root)
        let lr = LibraryRoot(id: "lr-1", sourceId: "s1", dirId: "", dirPath: "", displayName: "书库", maxDepth: 4, lastScannedAt: 123)
        let book = Book(
            sourceId: "s1", rootId: "lr-1", dirId: "d1", dirPath: "音书/书1", folderName: "书1",
            title: "书1", author: "作者", coverURL: "http://x/c.jpg", coverSource: .baike,
            coverItemId: "img1", trackCount: 3, totalSize: 900, discoveredAt: 1, scrapedAt: 2, coverLocked: true
        )
        XCTAssertTrue(store.save([lr], to: PersistenceStore.Name.libraryRoots))
        XCTAssertTrue(store.save([book], to: PersistenceStore.Name.books))
        XCTAssertTrue(store.exists(PersistenceStore.Name.libraryRoots))
        XCTAssertEqual(store.load([LibraryRoot].self, from: PersistenceStore.Name.libraryRoots)?.first?.displayName, "书库")
        let loaded = store.load([Book].self, from: PersistenceStore.Name.books)?.first
        XCTAssertEqual(loaded?.id, "s1|d1")
        XCTAssertEqual(loaded?.coverSource, .baike)
        XCTAssertEqual(loaded?.coverLocked, true)
        XCTAssertEqual(loaded?.trackCount, 3)
    }


    // MARK: - 阶段 C：Set-Cookie / 412 / 前导填充 / 分卷归并 / 单本入库

    func testQuarkMergeSetCookieOverwritesSameKeyAndAppendsNew() {
        XCTAssertEqual(
            QuarkParsing.mergeSetCookie(baseCookie: "a=1; __puus=old; b=2", setCookieHeaders: ["__puus=new; Path=/; HttpOnly"]),
            "a=1; __puus=new; b=2"
        )
        XCTAssertEqual(
            QuarkParsing.mergeSetCookie(baseCookie: "a=1", setCookieHeaders: ["__puus=n1; Path=/", "c=3; HttpOnly"]),
            "a=1; __puus=n1; c=3"
        )
        // 合并字段（逗号分隔多条）不误切 Expires 里的日期逗号
        let combined = "__puus=x; Expires=Wed, 21 Oct 2026 07:28:00 GMT, other=y; Path=/"
        XCTAssertEqual(
            QuarkParsing.mergeSetCookie(baseCookie: "a=1", setCookieHeaders: [combined]),
            "a=1; __puus=x; other=y"
        )
        // 空值删除
        XCTAssertEqual(QuarkParsing.mergeSetCookie(baseCookie: "a=1; b=2", setCookieHeaders: ["b=; Max-Age=0"]), "a=1")
        XCTAssertEqual(QuarkParsing.mergeSetCookie(baseCookie: "a=1", setCookieHeaders: []), "a=1")
    }

    func test412AndVideoMp4AndPaddedMp3Policy() {
        XCTAssertTrue(AudioResponsePolicy.shouldReresolve(status: 412))
        XCTAssertEqual(QuarkClient.probeVerdict(status: 412, contentType: nil, head: Data()), .failed(412))

        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("video/mp4"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("video/mp4; codecs=mp4a.40.2"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("video/quicktime"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("video/webm"))
        XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType("video/x-matroska"))

        // 前导 0x00 填充后 ID3 / MPEG 帧同步仍可识别（扫描前 64 字节）
        let paddedID3 = Data([0, 0, 0, 0]) + Data("ID3".utf8) + Data(repeating: 0, count: 16)
        XCTAssertEqual(AudioMagic.sniff(paddedID3), .mp3)
        let paddedMP3 = Data(repeating: 0, count: 12) + Data([0xFF, 0xFB, 0x90, 0x64]) + Data(repeating: 0, count: 16)
        XCTAssertEqual(AudioMagic.sniff(paddedMP3), .mp3)
        XCTAssertTrue(AudioMagic.isLikelyAudio(paddedMP3))
        // 填充超过 64 字节仍拒绝；JSON 仍拒绝
        XCTAssertNil(AudioMagic.sniff(Data(repeating: 0, count: 70) + Data([0xFF, 0xFB, 0x90, 0x64])))
        XCTAssertNil(AudioMagic.sniff(Data("{\"status\":401}".utf8)))
    }

    func testVolumeDirectoryNameRecognition() {
        for name in ["1-400", "401-800", "801-1200", "001~400", "第1-400集", "卷一", "卷1", "上", "中", "下", "上中下", "CD1", "Disc 1", "Part 1", "Vol.1"] {
            XCTAssertTrue(LibraryScanner.isVolumeDirectoryName(name), "应为分卷: \(name)")
        }
        for name in ["我的26岁女房客", "音书", "有声", "凡人修仙传", "三体 第2季", "封面", "1"] {
            XCTAssertFalse(LibraryScanner.isVolumeDirectoryName(name), "不应为分卷: \(name)")
        }
    }

    func testLibraryScannerMergesVolumeSubdirsIntoParentBook() async {
        let rootItems = [MediaItem(id: "d-nv", name: "我的26岁女房客", dir: true)]
        let parentItems = [
            MediaItem(id: "d-1", name: "1-400", dir: true),
            MediaItem(id: "d-2", name: "401-800", dir: true),
            MediaItem(id: "d-3", name: "801-1200", dir: true),
            MediaItem(id: "img", name: "cover.jpg", dir: false, ext: "jpg")
        ]
        let tree: [String: [MediaItem]] = [
            "": rootItems,
            "d-nv": parentItems,
            "d-1": [
                MediaItem(id: "a1", name: "001.mp3", dir: false, size: 100, ext: "mp3"),
                MediaItem(id: "a2", name: "002.mp3", dir: false, size: 100, ext: "mp3")
            ],
            "d-2": [
                MediaItem(id: "b1", name: "401.mp3", dir: false, size: 200, ext: "mp3"),
                MediaItem(id: "b2", name: "402.mp3", dir: false, size: 200, ext: "mp3")
            ],
            "d-3": [
                MediaItem(id: "c1", name: "801.mp3", dir: false, size: 300, ext: "mp3")
            ]
        ]
        let listing = FakeListing(tree: tree)
        let source = Source(id: "s1", type: .webdav, name: "源")
        let root = LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库")
        let result = await LibraryScanner(listing: listing).scan(root: root, source: source)
        XCTAssertEqual(result.books.count, 1)
        let book = result.books[0]
        XCTAssertEqual(book.folderName, "我的26岁女房客")
        XCTAssertEqual(book.title, "我的26岁女房客")
        XCTAssertEqual(book.dirId, "d-nv")
        XCTAssertEqual(book.trackCount, 5)
        XCTAssertEqual(book.totalSize, 900)
        XCTAssertEqual(book.volumeDirs?.map { $0.name }, ["1-400", "401-800", "801-1200"])
        XCTAssertEqual(book.volumeDirs?.map { $0.dirId }, ["d-1", "d-2", "d-3"])
        XCTAssertEqual(book.volumeDirs?.map { $0.trackCount }, [2, 2, 1])
        XCTAssertEqual(book.coverItemId, "img")
        XCTAssertEqual(result.coverItems[book.id]?.id, "img")

        // 分类目录（不同书名、非分卷命名）不得误并
        let categoryTree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-cat", name: "有声", dir: true)],
            "d-cat": [
                MediaItem(id: "d-bookA", name: "书A", dir: true),
                MediaItem(id: "d-bookB", name: "书B", dir: true)
            ],
            "d-bookA": [MediaItem(id: "x1", name: "1.mp3", dir: false, ext: "mp3")],
            "d-bookB": [MediaItem(id: "y1", name: "1.mp3", dir: false, ext: "mp3")]
        ]
        let catResult = await LibraryScanner(listing: FakeListing(tree: categoryTree)).scan(root: LibraryRoot(id: "r2", sourceId: "s1", dirId: "", displayName: "分类"), source: source)
        XCTAssertEqual(catResult.books.map { $0.folderName }, ["书A", "书B"])
        XCTAssertTrue(catResult.books.allSatisfy { $0.volumeDirs == nil })
    }

    func testSingleImportRootIdPreservedAcrossFullRootScan() {
        let singleRoot = LibraryScanner.singleRootId(sourceId: "s1", dirId: "d-nv")
        XCTAssertTrue(singleRoot.hasPrefix("single-"))
        XCTAssertNotEqual(singleRoot, LibraryScanner.singleRootId(sourceId: "s1", dirId: "d-other"))
        let singleBook = Book(sourceId: "s1", rootId: singleRoot, dirId: "d-nv", folderName: "我的26岁女房客", title: "我的26岁女房客")
        let fullRootBook = Book(sourceId: "s1", rootId: "r1", dirId: "d-other", folderName: "别的书", title: "别的书")
        // 单本入库：只替换该 single root 下条目，现有书库保留
        let afterSingle = LibraryScanner.merge(scanned: [singleBook], existing: [fullRootBook], rootId: singleRoot)
        XCTAssertEqual(Set(afterSingle.map { $0.id }), Set(["s1|d-nv", "s1|d-other"]))
        XCTAssertEqual(afterSingle.first { $0.id == "s1|d-nv" }?.rootId, singleRoot)
        // 整库重扫：单本条目（不同 rootId 且不在扫描集合）不被误删
        let afterFullScan = LibraryScanner.merge(scanned: [fullRootBook], existing: afterSingle, rootId: "r1")
        XCTAssertNotNil(afterFullScan.first { $0.id == "s1|d-nv" })
        XCTAssertEqual(afterFullScan.first { $0.id == "s1|d-nv" }?.rootId, singleRoot)
        XCTAssertEqual(afterFullScan.first { $0.id == "s1|d-other" }?.rootId, "r1")
        // 整库扫描再次扫到同一本书：仍保留单本独立 rootId（粘性）
        var scannedSingleWithRoot = singleBook
        scannedSingleWithRoot.rootId = "r1"
        let afterOverlap = LibraryScanner.merge(scanned: [fullRootBook, scannedSingleWithRoot], existing: afterSingle, rootId: "r1")
        XCTAssertEqual(afterOverlap.filter { $0.id == "s1|d-nv" }.count, 1)
        XCTAssertEqual(afterOverlap.first { $0.id == "s1|d-nv" }?.rootId, singleRoot)
    }

    func testBookVolumeDirsDecodeBackwardCompatible() throws {
        let legacyJSON = """
        {"id":"s1|d1","sourceId":"s1","rootId":"r1","dirId":"d1","dirPath":"书","folderName":"书","title":"书","author":"","narrator":"","desc":"","coverURL":"","coverSource":"vector","trackCount":2,"totalSize":100,"discoveredAt":1,"scrapedAt":0,"coverLocked":false}
        """
        let decoded = try JSONDecoder().decode(Book.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(decoded.volumeDirs)
        var book = decoded
        book.volumeDirs = [BookVolume(dirId: "d1", dirPath: "书/1-400", name: "1-400", trackCount: 2)]
        let encoded = try JSONEncoder().encode(book)
        let round = try JSONDecoder().decode(Book.self, from: encoded)
        XCTAssertEqual(round.volumeDirs?.first?.name, "1-400")
        XCTAssertEqual(round.volumeDirs?.first?.trackCount, 2)
    }

    // MARK: - 阶段 C（第 7 项）：有声书多源刮削

    func testXimalayaParseAndSelectionScoring() {
        let json = """
        {"response":{"docs":[
          {"title":"<em>我的26岁女房客</em> 点评","nickname":"解说君","intro":"x","cover_path":"//imagev2.xmcdn.com/a.jpg!op_type=3&columns=200","category_title":"文学","tracks":3,"play":999999,"is_finished":false,"score":9.9},
          {"title":"<em>我的26岁女房客</em>","nickname":"小航","intro":"我是简介","cover_path":"https://imagev2.xmcdn.com/b.jpg!op_type=3","category_title":"都市","tracks":1250,"play":12000000,"is_finished":true,"score":9.5},
          {"title":"我的26岁女房客 个人试听","nickname":"路人","intro":"y","cover_path":"","category_title":"","tracks":30,"play":50,"is_finished":false,"score":7}
        ]}}
        """
        let hits = AudiobookScraper.parseXimalaya(Data(json.utf8))
        XCTAssertEqual(hits.count, 3)
        let hit = AudiobookScraper.selectXimalaya(hits, query: "我的26岁女房客")
        XCTAssertEqual(hit?.title, "我的26岁女房客")
        XCTAssertEqual(hit?.narrator, "小航")
        XCTAssertEqual(hit?.desc, "我是简介")
        XCTAssertEqual(hit?.category, "都市")
        XCTAssertEqual(hit?.coverURL, "https://imagev2.xmcdn.com/b.jpg")
        XCTAssertEqual(hit?.trackCount, 1250)
        XCTAssertEqual(hit?.finished, true)
        XCTAssertEqual(hit?.source, .ximalaya)
        XCTAssertTrue(AudiobookScraper.isNoiseTitle("我的26岁女房客 点评"))
        // 仅剩几集的个人小专辑不命中
        let tiny = [AudiobookHit(source: .ximalaya, title: "我的26岁女房客", trackCount: 3)]
        XCTAssertNil(AudiobookScraper.selectXimalaya(tiny, query: "我的26岁女房客"))
    }

    func testQingtingParseFiltersTypeAndCoverSuffix() {
        let json = """
        {"data":{"data":{"docs":[
          {"type":"channel_ondemand","title":"大道朝天","podcaster":"声之优","description":"有声剧简介","cover":"//img.qingting.fm/a.jpg!200","program_count":690,"play_count":880000},
          {"type":"user","title":"不该被收录","podcaster":"x","description":"","cover":""}
        ]}}}
        """
        let hits = AudiobookScraper.parseQingting(Data(json.utf8))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "大道朝天")
        XCTAssertEqual(hits.first?.narrator, "声之优")
        XCTAssertEqual(hits.first?.desc, "有声剧简介")
        XCTAssertEqual(hits.first?.coverURL, "https://img.qingting.fm/a.jpg")
        XCTAssertEqual(hits.first?.trackCount, 690)
        XCTAssertEqual(hits.first?.source, .qingting)
    }

    func testWereadParseAuthorFillAndMarketingTitleProtection() {
        let json = """
        {"books":[{"bookInfo":{"title":"我的26岁女房客","author":"超级大坦克科比","intro":"原著简介","cover":"https://cdn.weread.qq.com/weread/cover/1/s_abc.jpg"}}]}
        """
        let hits = AudiobookScraper.parseWeread(Data(json.utf8))
        XCTAssertEqual(hits.first?.author, "超级大坦克科比")
        XCTAssertEqual(hits.first?.coverURL, "https://cdn.weread.qq.com/weread/cover/1/t6_abc.jpg")
        XCTAssertEqual(hits.first?.desc, "原著简介")

        XCTAssertEqual(AudiobookScraper.cleanPlatformTitle("【免费】我的26岁女房客丨主播作品"), "我的26岁女房客")
        XCTAssertEqual(AudiobookScraper.safeTitle(scraped: "【免费】我的26岁女房客丨主播作品", fallback: "我的26岁女房客"), "我的26岁女房客")
        // 营销长标题与干净书名不同 → 保留干净书名，不被营销标题覆盖
        XCTAssertEqual(AudiobookScraper.safeTitle(scraped: "【免费】限时特惠丨我的26岁女房客丨主播作品", fallback: "我的26岁女房客"), "我的26岁女房客")
        XCTAssertEqual(AudiobookScraper.safeTitle(scraped: "大道朝天", fallback: "大道朝天"), "大道朝天")
    }

    func testAudiobookNormalizeCoverURL() {
        XCTAssertEqual(AudiobookScraper.normalizeCoverURL("//a.xmcdn.com/x.jpg!op_type=3&columns=100"), "https://a.xmcdn.com/x.jpg")
        XCTAssertEqual(AudiobookScraper.normalizeCoverURL("http://b.qingting.fm/y.jpg!200"), "https://b.qingting.fm/y.jpg")
        XCTAssertEqual(AudiobookScraper.normalizeCoverURL("https://cdn.weread.qq.com/weread/cover/1/s_abc.jpg"), "https://cdn.weread.qq.com/weread/cover/1/t6_abc.jpg")
        XCTAssertEqual(AudiobookScraper.normalizeCoverURL("not a url"), "")
    }

    func testCoverScraperAudiobookChainAndDirectoryCoverStillFillsText() async {
        // 目录封面 + 喜马拉雅命中：封面锁定目录图，文本元数据补齐（不再整体跳过）
        let p1 = ProviderProbe()
        p1.directoryURL = "file:///tmp/local-cover.img"
        p1.ximalayaHit = AudiobookHit(
            source: .ximalaya, title: "我的26岁女房客", narrator: "小航", desc: "有声简介",
            category: "都市", coverURL: "https://img.example.com/xm.jpg", trackCount: 1200
        )
        let o1 = await makeCoverScraper(p1).scrape(book: Book(sourceId: "s1", dirId: "d1", folderName: "我的26岁女房客", title: "我的26岁女房客"))
        XCTAssertEqual(o1.coverSource, .directory)
        XCTAssertEqual(o1.coverURL, "file:///tmp/local-cover.img")
        XCTAssertEqual(o1.narrator, "小航")
        XCTAssertEqual(o1.category, "都市")
        XCTAssertEqual(o1.metaSource, "ximalaya")
        XCTAssertEqual(p1.ximalayaCalls, 1)
        XCTAssertEqual(p1.qingtingCalls, 0)
        XCTAssertEqual(p1.wereadCalls, 1)
        XCTAssertEqual(p1.doubanCalls, 1)
        XCTAssertEqual(p1.baikeCalls, 1)
        XCTAssertEqual(p1.sogouCalls, 0)
        XCTAssertEqual(p1.bingCalls, 0)

        // 喜马拉雅无命中 → 蜻蜓 FM；缺 author → 微信读书补原著作者；已有封面与作者 → 不再查百科
        let p2 = ProviderProbe()
        p2.qingtingHit = AudiobookHit(
            source: .qingting, title: "大道朝天", narrator: "声之优", desc: "蜻蜓简介",
            coverURL: "https://img.example.com/qt.jpg", trackCount: 690
        )
        p2.wereadHit = AudiobookHit(source: .weread, title: "大道朝天", author: "猫腻", coverURL: "https://img.example.com/wr.jpg")
        let o2 = await makeCoverScraper(p2).scrape(book: Book(sourceId: "s1", dirId: "d2", folderName: "大道朝天", title: "大道朝天"))
        XCTAssertEqual(o2.coverSource, .qingting)
        XCTAssertEqual(o2.coverURL, "https://img.example.com/qt.jpg")
        XCTAssertEqual(o2.narrator, "声之优")
        XCTAssertEqual(o2.author, "猫腻")
        XCTAssertEqual(o2.metaSource, "qingting")
        XCTAssertEqual(p2.ximalayaCalls, 1)
        XCTAssertEqual(p2.qingtingCalls, 1)
        XCTAssertEqual(p2.wereadCalls, 1)
        XCTAssertEqual(p2.doubanCalls, 0)
        XCTAssertEqual(p2.baikeCalls, 0)
        XCTAssertEqual(p2.sogouCalls, 0)
        XCTAssertEqual(p2.bingCalls, 0)
    }

    func testBookAndAlbumMetaNewOptionalFieldsBackwardCompatible() throws {
        let legacyBook = """
        {"id":"s1|d1","sourceId":"s1","rootId":"r1","dirId":"d1","dirPath":"书","folderName":"书","title":"书","author":"","narrator":"","desc":"","coverURL":"","coverSource":"vector","trackCount":1,"totalSize":10,"discoveredAt":1,"scrapedAt":0,"coverLocked":false}
        """
        var book = try JSONDecoder().decode(Book.self, from: Data(legacyBook.utf8))
        XCTAssertNil(book.category)
        XCTAssertNil(book.metaSource)
        XCTAssertNil(book.tags)
        XCTAssertNil(book.isFinished)
        book.category = "都市"
        book.metaSource = "ximalaya"
        book.tags = ["都市", "异能"]
        book.isFinished = true
        let round = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(round.category, "都市")
        XCTAssertEqual(round.metaSource, "ximalaya")
        XCTAssertEqual(round.tags, ["都市", "异能"])
        XCTAssertEqual(round.isFinished, true)
        XCTAssertEqual(round.coverSource, .vector)

        let legacyMeta = """
        {"srcId":"s1","srcName":"源","id":"d1","path":"p","name":"书","title":"书","author":"","narrator":"","desc":"","cover":"","url":"","at":0}
        """
        var meta = try JSONDecoder().decode(AlbumMeta.self, from: Data(legacyMeta.utf8))
        XCTAssertNil(meta.category)
        XCTAssertNil(meta.metaSource)
        XCTAssertNil(meta.tags)
        XCTAssertNil(meta.isFinished)
        meta.category = "都市"
        meta.metaSource = "ximalaya"
        meta.tags = ["都市"]
        meta.isFinished = false
        let metaRound = try JSONDecoder().decode(AlbumMeta.self, from: JSONEncoder().encode(meta))
        XCTAssertEqual(metaRound.category, "都市")
        XCTAssertEqual(metaRound.metaSource, "ximalaya")
        XCTAssertEqual(metaRound.tags, ["都市"])
        XCTAssertEqual(metaRound.isFinished, false)

        XCTAssertEqual(CoverSource(rawValue: "ximalaya"), .ximalaya)
        XCTAssertEqual(CoverSource(rawValue: "qingting"), .qingting)
        XCTAssertEqual(CoverSource(rawValue: "weread"), .weread)
        XCTAssertEqual(CoverSource(rawValue: "douban"), .douban)
        XCTAssertEqual(CoverSource(rawValue: "baike"), .baike)
        XCTAssertEqual(CoverSource.douban.displayName, "豆瓣读书")
    }

    func testXimalayaRevisionSearchParseDerivativePenaltyAndAuthor() {
        // revision/search 形状：data.result.response.docs；is_finished 为数字（2=完结）
        let json = """
        {"ret":200,"data":{"result":{"response":{"docs":[
          {"id":79232910,"title":"【官方续集】我的26岁女房客丨头陀渊工作室丨超级大坦克科比著丨爆笑都市","nickname":"头陀渊讲故事","intro":"官方续集正在更新中 作者：超级大坦克科比剧情梗概：简微出国后","cover_path":"//imagev2.xmcdn.com/a.jpeg!op_type=3&columns=290&rows=290","category_title":"有声书","tracks":1119,"play":781167571,"is_finished":2,"score":8.8},
          {"id":85091511,"title":"我的26岁女房客丨爆笑都市爽文丨全文VIP免费","nickname":"大喇叭工作室","intro":"都市爽文","cover_path":"//imagev2.xmcdn.com/b.jpeg!op_type=3","category_title":"有声书","tracks":1016,"play":14139156,"is_finished":0,"score":0}
        ]}}}}
        """
        let hits = AudiobookScraper.parseXimalaya(Data(json.utf8))
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits.first?.albumId, "79232910")
        XCTAssertEqual(hits.first?.finished, true)
        XCTAssertEqual(hits.first?.author, "超级大坦克科比")
        XCTAssertEqual(hits.first?.category, "有声书")
        // 续集降权：查询正传时选非续集条目
        let hit = AudiobookScraper.selectXimalaya(hits, query: "我的26岁女房客")
        XCTAssertEqual(hit?.albumId, "85091511")
        XCTAssertEqual(hit?.narrator, "大喇叭工作室")
        XCTAssertTrue(AudiobookScraper.isDerivativeTitle("【官方续集】我的26岁女房客", query: "我的26岁女房客"))
        XCTAssertFalse(AudiobookScraper.isDerivativeTitle("【官方续集】我的26岁女房客", query: "我的26岁女房客 续集"))
    }

    func testXimalayaAlbumDetailParsesHighResCoverTagsAndDesc() {
        let json = """
        {"ret":200,"data":{"mainInfo":{"albumTitle":"我的26岁女房客","cover":"//imagev2.xmcdn.com/full.jpeg","shortIntro":"<p>正文简介</p>购买须知：本专辑每周更新。","richIntro":"<p>富文本简介</p>","crumbs":{"categoryTitle":"有声书"},"tags":[],"isFinished":2,"playCount":123456},"anchorInfo":{"anchorName":"头陀渊讲故事"}}}
        """
        let detail = AudiobookScraper.parseXimalayaAlbum(Data(json.utf8))
        XCTAssertEqual(detail?.coverURL, "https://imagev2.xmcdn.com/full.jpeg")
        XCTAssertEqual(detail?.narrator, "头陀渊讲故事")
        XCTAssertEqual(detail?.category, "有声书")
        XCTAssertEqual(detail?.finished, true)
        XCTAssertEqual(detail?.desc, "正文简介")
        XCTAssertEqual(detail?.title, "我的26岁女房客")

        // 标签数组（字典或字符串）解析
        let tagged = """
        {"data":{"mainInfo":{"albumTitle":"书","cover":"//a.xmcdn.com/c.jpg","shortIntro":"s","tags":[{"tagName":"都市"},{"name":"爽文"},"多人剧"],"isFinished":0},"anchorInfo":{"anchorName":"主播"}}}
        """
        XCTAssertEqual(AudiobookScraper.parseXimalayaAlbum(Data(tagged.utf8))?.tags, ["都市", "爽文", "多人剧"])
        XCTAssertEqual(AudiobookScraper.parseXimalayaAlbum(Data(tagged.utf8))?.finished, false)

        // 详情合并：用高清封面/标签/完结状态覆盖搜索摘要，保留集数
        let base = AudiobookHit(source: .ximalaya, title: "我的26岁女房客", desc: "旧简介", coverURL: "https://img/thumb.jpeg", trackCount: 1016, albumId: "1")
        let merged = AudiobookScraper.mergeXimalayaDetail(base, AudiobookHit(source: .ximalaya, title: "我的26岁女房客", narrator: "头陀渊", desc: "新简介", category: "有声书", coverURL: "https://imagev2.xmcdn.com/full.jpeg", finished: true, tags: ["都市"]))
        XCTAssertEqual(merged.coverURL, "https://imagev2.xmcdn.com/full.jpeg")
        XCTAssertEqual(merged.desc, "新简介")
        XCTAssertEqual(merged.narrator, "头陀渊")
        XCTAssertEqual(merged.tags, ["都市"])
        XCTAssertEqual(merged.finished, true)
        XCTAssertEqual(merged.trackCount, 1016)
        XCTAssertEqual(merged.albumId, "1")
    }

    func testDoubanParseAuthorAndCover() {
        let json = """
        [{"url":"https://book.douban.com/subject/26930726/","pic":"https://img3.doubanio.com/view/subject/s/public/s29203200.jpg","title":"天空的城1","year":"2017","author_name":"超级大坦克科比","id":"26930726","type":"b"}]
        """
        let hits = AudiobookScraper.parseDouban(Data(json.utf8))
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.source, .douban)
        XCTAssertEqual(hits.first?.author, "超级大坦克科比")
        XCTAssertEqual(hits.first?.coverURL, "https://img3.doubanio.com/view/subject/l/public/s29203200.jpg")
        let hit = AudiobookScraper.selectDouban(hits, query: "我的26岁女房客")
        XCTAssertEqual(hit?.author, "超级大坦克科比")
        // 无作者无封面的条目被过滤
        XCTAssertNil(AudiobookScraper.selectDouban([AudiobookHit(source: .douban, title: "空条目")], query: "x"))
    }

    func testCleanDescTrimsMarketingTailAndAuthorExtraction() {
        let desc = AudiobookScraper.cleanDesc("<p>一段好听的故事。</p>购买须知：每周更新，严禁转载。")
        XCTAssertEqual(desc, "一段好听的故事。")
        XCTAssertEqual(AudiobookScraper.extractAuthor(title: "我的26岁女房客丨头陀渊工作室丨超级大坦克科比著丨爆笑都市", intro: ""), "超级大坦克科比")
        XCTAssertEqual(AudiobookScraper.extractAuthor(title: "某书", intro: "作者：猫腻 简介：这是一个故事"), "猫腻")
        XCTAssertEqual(AudiobookScraper.extractAuthor(title: "大道朝天", intro: "猫腻著，精彩玄幻"), "猫腻")
        XCTAssertEqual(AudiobookScraper.extractAuthor(title: "无作者信息", intro: "随便写写"), "")
    }

    func testCoverScraperDoubanFillsAuthorAfterWereadMiss() async {
        let probe = ProviderProbe()
        probe.qingtingHit = AudiobookHit(
            source: .qingting, title: "我的26岁女房客", narrator: "小航", desc: "蜻蜓简介",
            coverURL: "https://img.example.com/qt.jpg", trackCount: 1000
        )
        probe.doubanHit = AudiobookHit(source: .douban, title: "天空的城1", author: "超级大坦克科比")
        let outcome = await makeCoverScraper(probe).scrape(book: Book(sourceId: "s1", dirId: "d3", folderName: "我的26岁女房客", title: "我的26岁女房客"))
        XCTAssertEqual(outcome.coverSource, .qingting)
        XCTAssertEqual(outcome.narrator, "小航")
        XCTAssertEqual(outcome.author, "超级大坦克科比")
        XCTAssertEqual(outcome.metaSource, "qingting")
        XCTAssertEqual(probe.ximalayaCalls, 1)
        XCTAssertEqual(probe.qingtingCalls, 1)
        XCTAssertEqual(probe.wereadCalls, 1)
        XCTAssertEqual(probe.doubanCalls, 1)
        XCTAssertEqual(probe.baikeCalls, 0)
        XCTAssertEqual(probe.sogouCalls, 0)
    }

    func testCoverScraperPassesThroughTagsAndFinished() async {
        let probe = ProviderProbe()
        probe.ximalayaHit = AudiobookHit(
            source: .ximalaya, title: "大道朝天", author: "猫腻", narrator: "声之优", desc: "简介",
            category: "有声书", coverURL: "https://img.example.com/xm.jpg", trackCount: 1009,
            finished: true, tags: ["玄幻", "修仙"]
        )
        let outcome = await makeCoverScraper(probe).scrape(book: Book(sourceId: "s1", dirId: "d4", folderName: "大道朝天", title: "大道朝天"))
        XCTAssertEqual(outcome.tags, ["玄幻", "修仙"])
        XCTAssertEqual(outcome.isFinished, true)
        XCTAssertEqual(outcome.author, "猫腻")
        XCTAssertEqual(outcome.category, "有声书")
    }

    // MARK: - 阶段 D：分卷父书名回溯 / 旧残留吸收 / 全格式识别 / 批量刮削规划

    func testVolumeDirectoryNameRecognitionExtendedAndEffectiveBookName() {
        for name in [
            "1-400", "401-800", "801-1200", "001~400", "801-1200(完)", "801-1200完结", "1-400集",
            "第1-400回", "第1卷", "第2部", "第3册", "第4集", "第5季", "第6篇", "第7辑",
            "卷一", "卷1", "上", "中", "下", "前", "后", "续", "终", "番外", "花絮", "彩蛋", "全集",
            "上中下", "上中下册", "CD1", "Disc 1", "Part 1", "Vol.1", "Volume 2", "Season 1", "S01",
            "我的26岁女房客 1-400",
            "1~400", "401~800", "801~1200", "1201~1509end", "1201-1509END", "1201~1509 完", "801-1200[全集]",
            "猎罪者丨001-400丨", "猎罪者丨401-835丨完", "黄金瞳丨201-400丨", "莽荒纪｜801-结局｜",
            "雍正皇帝｜播音周正龙｜201-262｜全集", "探龙 _ 奇门遁甲，玄术江湖（001-350）",
            "探龙 _ 奇门遁甲，玄术江湖（351-728完）", "第1-7季", "第4季-书简湖问心局", "第7季-终局之战",
            "第3卷 烛龙风云1", "第0卷 仙界篇外传", "07第七部", "01第一部", "01.《朱元璋篇》", "01夺宫初政",
            "大主宰（上部）", "大主宰（下部）", "官神｜上部-1227集", "官神｜下部-947集",
            "①鬼吹灯之精绝古城", "《鬼吹灯1》系列合集（旁白：有声的紫襟）天下霸唱著，领衔多人有声剧",
            "盗墓笔记1之七星鲁王宫(周建龙)[42回]", "盗墓笔记8之大结局上", "花絮小剧场"
        ] {
            XCTAssertTrue(LibraryScanner.isVolumeDirectoryName(name), "应为分卷: \(name)")
        }
        for name in ["我的26岁女房客", "1984", "三体 第2季", "音书", "有声", "封面", "资料", "1", "", "80-90年代", "1509end", "1201~1509ending",
                     "剑来有声书1-7季", "320k高清合集", "豆豆长篇三部曲：天幕红尘（全）曹东播讲", "圣斗士星矢 (1986)",
                     "豆豆长篇三部曲：遥远的救世主(主播：夜玖 缺失第91集)"] {
            XCTAssertFalse(LibraryScanner.isVolumeDirectoryName(name), "不应为分卷: \(name)")
        }
        for name in ["mp3", "M4A", "音频", "audio", "flac"] {
            XCTAssertTrue(LibraryScanner.isVolumeOrContainerName(name), "应为容器: \(name)")
        }
        XCTAssertTrue(LibraryScanner.isVolumeOrContainerName("1-400"))
        XCTAssertFalse(LibraryScanner.isVolumeOrContainerName("我的26岁女房客"))
        XCTAssertFalse(LibraryScanner.isContainerDirectoryName("1-400"))

        XCTAssertEqual(
            LibraryScanner.effectiveBookName(folderName: "1-400", dirPath: "音书/有声/我的26岁女房客/1-400"),
            "我的26岁女房客"
        )
        XCTAssertEqual(
            LibraryScanner.effectiveBookName(folderName: "CD1", dirPath: "书/我的书/1-400/CD1"),
            "我的书"
        )
        XCTAssertEqual(
            LibraryScanner.effectiveBookName(folderName: "我的26岁女房客", dirPath: "音书/有声/我的26岁女房客"),
            "我的26岁女房客"
        )
        XCTAssertEqual(LibraryScanner.effectiveBookName(folderName: "1-400", dirPath: "1-400"), "1-400")
    }

    func testLibraryScannerMergesVolumesWithFlvWmaAndNoiseSubdirs() async {
        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-nv", name: "我的26岁女房客", dir: true)],
            "d-nv": [
                MediaItem(id: "d-1", name: "1-400", dir: true),
                MediaItem(id: "d-2", name: "401-800", dir: true),
                MediaItem(id: "d-3", name: "801-1200(完)", dir: true),
                MediaItem(id: "d-cover", name: "封面", dir: true),
                MediaItem(id: "d-text", name: "文本", dir: true),
                MediaItem(id: "img", name: "cover.jpg", dir: false, ext: "jpg")
            ],
            "d-1": [
                MediaItem(id: "f1", name: "001.mp3", dir: false, size: 100, ext: "mp3"),
                MediaItem(id: "f2", name: "002.flv", dir: false, size: 200, ext: "flv"),
                MediaItem(id: "f4", name: "004.mp3", dir: false, size: 100, ext: "mp3"),
                MediaItem(id: "d-1a", name: "mp3", dir: true)
            ],
            "d-1a": [MediaItem(id: "f3", name: "003.wma", dir: false, size: 300, ext: "wma")],
            "d-2": [
                MediaItem(id: "g1", name: "401.mp3", dir: false, size: 200, ext: "mp3"),
                MediaItem(id: "g2", name: "402.mp3", dir: false, size: 200, ext: "mp3")
            ],
            "d-3": [MediaItem(id: "h1", name: "801.mp3", dir: false, size: 300, ext: "mp3")],
            "d-cover": [MediaItem(id: "img2", name: "poster.png", dir: false, ext: "png")],
            "d-text": [MediaItem(id: "t1", name: "readme.txt", dir: false, ext: "txt")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"),
            source: source
        )
        XCTAssertEqual(result.books.count, 1)
        let book = result.books[0]
        XCTAssertEqual(book.folderName, "我的26岁女房客")
        XCTAssertEqual(book.title, "我的26岁女房客")
        XCTAssertEqual(book.dirId, "d-nv")
        XCTAssertEqual(book.volumeDirs?.map { $0.name }, ["1-400", "401-800", "801-1200(完)"])
        XCTAssertEqual(book.volumeDirs?.map { $0.trackCount }, [4, 2, 1])
        XCTAssertEqual(book.trackCount, 7)
        XCTAssertEqual(book.totalSize, 1400)
        XCTAssertEqual(book.coverItemId, "img")
    }

    func testLibraryScannerSingleVolumeWithParentDirectAudio() async {
        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-solo", name: "单卷书", dir: true)],
            "d-solo": [
                MediaItem(id: "p0", name: "试听.mp3", dir: false, size: 50, ext: "mp3"),
                MediaItem(id: "d-only", name: "1-400", dir: true),
                MediaItem(id: "d-aux", name: "资料", dir: true)
            ],
            "d-only": [
                MediaItem(id: "p1", name: "001.flv", dir: false, size: 60, ext: "flv"),
                MediaItem(id: "p2", name: "002.wma", dir: false, size: 60, ext: "wma")
            ],
            "d-aux": [MediaItem(id: "t", name: "note.txt", dir: false, ext: "txt")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"),
            source: source
        )
        XCTAssertEqual(result.books.count, 1)
        let book = result.books[0]
        XCTAssertEqual(book.folderName, "单卷书")
        XCTAssertEqual(book.title, "单卷书")
        XCTAssertEqual(book.volumeDirs?.map { $0.name }, ["1-400"])
        XCTAssertEqual(book.trackCount, 3)
        XCTAssertEqual(book.totalSize, 170)
    }

    func testLibraryScannerRootNeverMergesVolumeSubdirs() async {
        let tree: [String: [MediaItem]] = [
            "": [
                MediaItem(id: "d-1", name: "1-400", dir: true),
                MediaItem(id: "d-2", name: "401-800", dir: true)
            ],
            "d-1": [MediaItem(id: "a", name: "a.mp3", dir: false, ext: "mp3")],
            "d-2": [MediaItem(id: "b", name: "b.wma", dir: false, ext: "wma")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"),
            source: source
        )
        XCTAssertEqual(result.books.count, 2)
        XCTAssertEqual(Set(result.books.map { $0.dirId }), Set(["d-1", "d-2"]))
        XCTAssertTrue(result.books.allSatisfy { $0.volumeDirs == nil })
    }

    func testLibraryScannerVolumeLeafFallsBackToParentBookName() async {
        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-nv", name: "我的26岁女房客", dir: true)],
            "d-nv": [
                MediaItem(id: "d-1", name: "1-400", dir: true),
                MediaItem(id: "d-other", name: "第二本书", dir: true)
            ],
            "d-1": [MediaItem(id: "a", name: "a.mp3", dir: false, ext: "mp3")],
            "d-other": [MediaItem(id: "b", name: "b.mp3", dir: false, ext: "mp3")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"),
            source: source
        )
        XCTAssertEqual(result.books.count, 2)
        let volumeLeaf = result.books.first { $0.dirId == "d-1" }
        XCTAssertEqual(volumeLeaf?.folderName, "我的26岁女房客")
        XCTAssertEqual(volumeLeaf?.title, "我的26岁女房客")
        XCTAssertFalse(result.books.contains { $0.folderName == "1-400" })
    }

    func testMergeAbsorbsOldVolumeResidue() {
        let parent = Book(
            sourceId: "s1", rootId: "r1", dirId: "d-nv", dirPath: "书/我的26岁女房客",
            folderName: "我的26岁女房客", title: "我的26岁女房客",
            volumeDirs: [
                BookVolume(dirId: "d-1", dirPath: "书/我的26岁女房客/1-400", name: "1-400", trackCount: 2),
                BookVolume(dirId: "d-2", dirPath: "书/我的26岁女房客/401-800", name: "401-800", trackCount: 2)
            ]
        )
        let oldSingleRoot = "single-abc"
        let oldOne = Book(id: "s1|d-1", sourceId: "s1", rootId: oldSingleRoot, dirId: "d-1", folderName: "1-400", title: "1-400")
        let oldTwo = Book(id: "s1|d-2", sourceId: "s1", rootId: "", dirId: "d-2", folderName: "401-800", title: "401-800")
        let other = Book(id: "s1|d-x", sourceId: "s1", rootId: "r2", dirId: "d-x", folderName: "别的书", title: "别的书")
        let merged = LibraryScanner.merge(scanned: [parent], existing: [oldOne, oldTwo, other], rootId: "r1")
        XCTAssertNotNil(merged.first { $0.id == "s1|d-nv" })
        XCTAssertNil(merged.first { $0.id == "s1|d-1" })
        XCTAssertNil(merged.first { $0.id == "s1|d-2" })
        XCTAssertNotNil(merged.first { $0.id == "s1|d-x" })
    }

    func testBrowseScrapeTargetPlannerNormalizesVolumesAndCategory() {
        let crumbs = [
            ScrapePlanCrumb(id: "", name: "夸克", path: ""),
            ScrapePlanCrumb(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")
        ]
        let volumes = ["1-400", "401-800", "801-1200"].map {
            ScrapePlanFolder(id: "d-V-" + $0, name: $0, path: "音书/有声/我的26岁女房客/" + $0)
        }
        let noise = ScrapePlanFolder(id: "d-cover", name: "封面", path: "音书/有声/我的26岁女房客/封面")
        let setPlan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-nv", currentName: "我的26岁女房客",
            currentPath: "音书/有声/我的26岁女房客",
            subfolders: [noise] + volumes, breadcrumbs: crumbs
        )
        XCTAssertEqual(setPlan, [ScrapePlanTarget(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")])

        let insideCrumbs = crumbs + [
            ScrapePlanCrumb(id: "d-V-1-400", name: "1-400", path: "音书/有声/我的26岁女房客/1-400")
        ]
        let inside = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-V-1-400", currentName: "1-400",
            currentPath: "音书/有声/我的26岁女房客/1-400",
            subfolders: [], breadcrumbs: insideCrumbs
        )
        XCTAssertEqual(inside, [ScrapePlanTarget(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")])

        // 面包屑没有父书 crumb 时用路径回溯，且绝不拿最顶层来源名当书名
        let shallowCrumbs = [
            ScrapePlanCrumb(id: "", name: "夸克云盘", path: ""),
            ScrapePlanCrumb(id: "d-V-1-400", name: "1-400", path: "音书/有声/我的26岁女房客/1-400")
        ]
        let fallback = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-V-1-400", currentName: "1-400",
            currentPath: "音书/有声/我的26岁女房客/1-400",
            subfolders: [], breadcrumbs: shallowCrumbs
        )
        XCTAssertEqual(fallback, [ScrapePlanTarget(id: "d-V-1-400", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客/1-400")])

        // 分类目录：并列多本不同书名，逐目录列出，不合并
        let category = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-ys", currentName: "有声", currentPath: "音书/有声",
            subfolders: [
                ScrapePlanFolder(id: "d-a", name: "书A", path: "音书/有声/书A"),
                ScrapePlanFolder(id: "d-b", name: "书B", path: "音书/有声/书B")
            ],
            breadcrumbs: [ScrapePlanCrumb(id: "", name: "夸克", path: ""), ScrapePlanCrumb(id: "d-ys", name: "有声", path: "音书/有声")]
        )
        XCTAssertEqual(category.map { $0.name }, ["书A", "书B"])
        XCTAssertEqual(category.map { $0.id }, ["d-a", "d-b"])

        // 来源根目录绝不做分卷集折叠
        let rootPlan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "", currentName: "夸克", currentPath: "",
            subfolders: [
                ScrapePlanFolder(id: "d-1", name: "1-400", path: "1-400"),
                ScrapePlanFolder(id: "d-2", name: "401-800", path: "401-800")
            ],
            breadcrumbs: [ScrapePlanCrumb(id: "", name: "夸克", path: "")]
        )
        XCTAssertEqual(rootPlan.count, 2)
        XCTAssertEqual(rootPlan.map { $0.name }, ["1-400", "401-800"])
    }

    func testCleanBookTitleNewNoiseFormatsAndTrailingRange() {
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("我的26岁女房客 1-400"), "我的26岁女房客")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("我的26岁女房客（1-400）"), "我的26岁女房客")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("书 801-1200(完)"), "书")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("我的26岁女房客"), "我的26岁女房客")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("1984"), "1984")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("三体 FLV"), "三体")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("诡秘之主 MKV"), "诡秘之主")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("盗墓笔记 WMA"), "盗墓笔记")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("【FLV】天官赐福"), "天官赐福")
    }

    func testAudioExtExpandedNativeAndExtendedLayers() {
        XCTAssertEqual(AudioExt.all.count, 56)
        for ext in ["flv", "wma", "aiff", "caf", "alac", "m4r", "mov", "mkv", "webm", "avi", "3gp", "3g2", "ts", "m2ts", "aac", "ogg"] {
            XCTAssertTrue(AudioExt.isAudio(ext), "应识别: \(ext)")
        }
        XCTAssertTrue(AudioExt.isAudio("FLV"))
        for ext in ["mp3", "m4a", "m4b", "m4r", "aac", "flac", "wav", "aiff", "caf", "alac", "ac3", "eac3", "amr", "mov", "3g2"] {
            XCTAssertTrue(AudioExt.isNativelyPlayable(ext), "应原生可播: \(ext)")
        }
        for ext in ["wma", "flv", "ogg", "opus", "ape", "mkv", "rm", "webm", "avi"] {
            XCTAssertFalse(AudioExt.isNativelyPlayable(ext), "应为扩展格式: \(ext)")
        }
        XCTAssertTrue(MediaItem(id: "1", name: "a.wma", dir: false, ext: "wma").needsTranscode)
        XCTAssertTrue(MediaItem(id: "2", name: "a.flv", dir: false, ext: "flv").needsTranscode)
        XCTAssertFalse(MediaItem(id: "3", name: "a.aiff", dir: false, ext: "aiff").needsTranscode)
        XCTAssertFalse(MediaItem(id: "4", name: "a.mov", dir: false, ext: "mov").needsTranscode)
    }

    func testQuarkParsingTrimTrailingSpaceAndMIMEExtension() {
        XCTAssertEqual(QuarkParsing.extensionOf(" 第1集.MP3  "), "mp3")
        XCTAssertEqual(QuarkParsing.extensionOf("file.FLV"), "flv")
        XCTAssertEqual(QuarkParsing.extensionOf("noext"), "")
        XCTAssertEqual(QuarkParsing.extensionOf(".mp3"), "")
        XCTAssertEqual(QuarkParsing.extensionOf("a.verylongext"), "")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("video/x-flv"), "flv")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("audio/x-ms-wma"), "wma")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("audio/mpeg"), "mp3")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("video/mp4; codecs=avc1"), "mp4")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("video/x-ms-asf"), "asf")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("audio/x-aiff"), "aiff")
        XCTAssertEqual(QuarkParsing.extensionFromMIME("application/octet-stream"), "")

        let json = """
        {"data":{"list":[
          {"fid":"1","file_name":"第1集.flv","file_type":1,"format_type":"audio/mpeg","size":10},
          {"fid":"2","file_name":"第2集","file_type":1,"format_type":"video/x-flv","size":20},
          {"fid":"3","file_name":"第3集 ","file_type":1,"format_type":"audio/x-ms-wma","size":30},
          {"fid":"4","file_name":"第4集.wma","file_type":1,"format_type":"audio/x-ms-wma","size":30}
        ]}}
        """
        let parsed = QuarkParsing.parseList(Data(json.utf8))
        XCTAssertEqual(parsed?.items.map { $0.ext }, ["flv", "flv", "wma", "wma"])
        XCTAssertEqual(parsed?.items.map { $0.name }, ["第1集.flv", "第2集", "第3集 ", "第4集.wma"])
    }

    func testAudioMagicNewContainers() {
        XCTAssertEqual(AudioMagic.sniff(Data([0x46, 0x4C, 0x56, 0x01, 0, 0, 0, 0])), .flv)
        XCTAssertEqual(AudioMagic.sniff(Data([0x30, 0x26, 0xB2, 0x75, 0x8E, 0x66, 0xCF, 0x11])), .asf)
        XCTAssertEqual(AudioMagic.sniff(Data("#!AMR".utf8) + Data(repeating: 0, count: 4)), .amr)
        XCTAssertEqual(AudioMagic.sniff(Data("caff".utf8) + Data(repeating: 0, count: 4)), .caf)
        XCTAssertEqual(AudioMagic.sniff(Data(".RMF".utf8) + Data(repeating: 0, count: 4)), .rm)
        XCTAssertEqual(AudioMagic.sniff(Data("RIFF".utf8) + Data([0, 0, 0, 0]) + Data("AVI ".utf8)), .avi)
        XCTAssertEqual(AudioMagic.sniff(Data([0, 0, 0, 0]) + Data([0x46, 0x4C, 0x56, 0x01]) + Data(repeating: 0, count: 8)), .flv)
        XCTAssertNil(AudioMagic.sniff(Data("{\"status\":401}".utf8)))
    }

    func testAudioResponsePolicyAndProxyWireNewFormats() {
        for type in ["video/x-flv", "video/x-ms-asf", "video/x-matroska", "video/webm", "video/3gpp", "video/x-m4v", "video/avi", "video/x-unknown", "audio/x-ms-wma", "audio/x-flac"] {
            XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType(type), "应放行: \(type)")
        }
        for type in ["text/plain", "image/jpeg", "application/json", "application/xml"] {
            XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType(type), "应拒收: \(type)")
        }
        XCTAssertEqual(ProxyWire.contentType(for: "FLV"), "video/x-flv")
        XCTAssertEqual(ProxyWire.contentType(for: "wma"), "audio/x-ms-wma")
        XCTAssertEqual(ProxyWire.contentType(for: "asf"), "audio/x-ms-asf")
        XCTAssertEqual(ProxyWire.contentType(for: "aiff"), "audio/aiff")
        XCTAssertEqual(ProxyWire.contentType(for: "caf"), "audio/x-caf")
        XCTAssertEqual(ProxyWire.contentType(for: "amr"), "audio/amr")
        XCTAssertEqual(ProxyWire.contentType(for: "mov"), "video/quicktime")
        XCTAssertEqual(ProxyWire.contentType(for: "mkv"), "video/x-matroska")
        XCTAssertEqual(ProxyWire.contentType(for: "ape"), "audio/x-ape")
        XCTAssertEqual(ProxyWire.contentType(for: "alac"), "audio/mp4")
        XCTAssertEqual(ProxyWire.contentType(for: "ac3"), "audio/ac3")
        XCTAssertEqual(ProxyWire.contentType(for: " M4B "), "audio/mp4")
    }

    func testCoverScraperUsesParentBookNameForVolumeFolder() async {
        let probe = ProviderProbe()
        let book = Book(
            sourceId: "s1", dirId: "d-1", dirPath: "音书/有声/我的26岁女房客/1-400",
            folderName: "1-400", title: "1-400"
        )
        _ = await makeCoverScraper(probe).scrape(book: book)
        XCTAssertTrue(probe.queries.contains { $0.contains("我的26岁女房客") })
        XCTAssertFalse(probe.queries.contains { $0.contains("1-400") })
    }

    // MARK: - 阶段 E：三层播放引擎 / 自定义封面 / 章节缓存 / 上次播放定位 / 并发分页

    private func makeFLVHeader() -> Data {
        Data([0x46, 0x4C, 0x56, 0x01, 0x04, 0x00, 0x00, 0x00, 0x09, 0x00, 0x00, 0x00, 0x00])
    }

    private func makeFLVTag(type: UInt8, payload: [UInt8]) -> Data {
        var d = Data()
        let size = payload.count
        d.append(type)
        d.append(UInt8((size >> 16) & 0xFF))
        d.append(UInt8((size >> 8) & 0xFF))
        d.append(UInt8(size & 0xFF))
        d.append(contentsOf: [0, 0, 0, 0]) // timestamp (3) + extended (1)
        d.append(contentsOf: [0, 0, 0]) // stream id
        d.append(contentsOf: payload)
        let prev = UInt32(11 + size)
        d.append(UInt8((prev >> 24) & 0xFF))
        d.append(UInt8((prev >> 16) & 0xFF))
        d.append(UInt8((prev >> 8) & 0xFF))
        d.append(UInt8(prev & 0xFF))
        return d
    }

    private func expectedADTSHeader(profile: Int, srIndex: Int, channels: Int, rawCount: Int) -> Data {
        let len: Int = 7 + rawCount
        let profileBits: Int = (profile & 0x03) << 6
        let srBits: Int = (srIndex & 0x0F) << 2
        let channelHigh: Int = (channels >> 2) & 0x01
        let channelLow: Int = (channels & 0x03) << 6
        let lenHigh: Int = (len >> 11) & 0x03
        let b0: UInt8 = 0xFF
        let b1: UInt8 = 0xF1
        let b2: UInt8 = UInt8(profileBits | srBits | channelHigh)
        let b3: UInt8 = UInt8(channelLow | lenHigh)
        let b4: UInt8 = UInt8((len >> 3) & 0xFF)
        let b5: UInt8 = UInt8(((len & 0x07) << 5) | 0x1F)
        let b6: UInt8 = 0xFC
        var out = Data()
        out.append(contentsOf: [b0, b1, b2, b3, b4, b5, b6])
        return out
    }

    func testFLVRemuxerExtractsAACToADTS() throws {
        // AudioSpecificConfig: AAC-LC (AOT=2), 44100Hz (samplingIndex=4), 立体声 (channel=2) → 0x12 0x10
        let seqTag = makeFLVTag(type: 0x08, payload: [0xAF, 0x00, 0x12, 0x10])
        let frame1: [UInt8] = [0x21, 0x22, 0x23, 0x24, 0x25]
        let frame2: [UInt8] = [0x31, 0x32, 0x33]
        let videoTag = makeFLVTag(type: 0x09, payload: [0x17, 0x00, 0x00, 0x00, 0x00, 0x01, 0x02])
        let tag1 = makeFLVTag(type: 0x08, payload: [0xAF, 0x01] + frame1)
        let tag2 = makeFLVTag(type: 0x08, payload: [0xAF, 0x01] + frame2)
        let flv = makeFLVHeader() + seqTag + videoTag + tag1 + tag2

        guard case .aac(let out) = try FLVAudioRemuxer.remux(flv) else {
            return XCTFail("应解包为 AAC(ADTS)")
        }
        let expected = expectedADTSHeader(profile: 1, srIndex: 4, channels: 2, rawCount: frame1.count)
            + Data(frame1)
            + expectedADTSHeader(profile: 1, srIndex: 4, channels: 2, rawCount: frame2.count)
            + Data(frame2)
        XCTAssertEqual(out, expected)
        XCTAssertEqual(out.count, 7 + frame1.count + 7 + frame2.count)
        // ADTS 同步字 0xFFF
        XCTAssertEqual(Array(out.prefix(2)), [0xFF, 0xF1])
        // 扩展判定：flv / f4a / f4v 走解包，wma 等不走
        for ext in ["flv", "FLV", " f4a ", "f4v"] {
            XCTAssertTrue(AudioExt.isFLVRemuxable(ext), "应可解包: \(ext)")
        }
        for ext in ["wma", "mp3", "m4a", "ogg", "mkv", ""] {
            XCTAssertFalse(AudioExt.isFLVRemuxable(ext), "不应解包: \(ext)")
        }
    }

    func testFLVRemuxerExtractsMP3AndWritesFile() throws {
        let p1: [UInt8] = [0xFF, 0xFB, 0x90, 0x00, 0x11]
        let p2: [UInt8] = [0xFF, 0xFB, 0x90, 0x00, 0x22]
        // SoundFormat 2 (MP3) + SoundFormat 14 (MPEG audio 8kHz)
        let t1 = makeFLVTag(type: 0x08, payload: [0x2F] + p1)
        let t2 = makeFLVTag(type: 0x08, payload: [0xEF] + p2)
        let flv = makeFLVHeader() + t1 + t2
        guard case .mp3(let out) = try FLVAudioRemuxer.remux(flv) else {
            return XCTFail("应解包为 MP3")
        }
        XCTAssertEqual(out, Data(p1 + p2))

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ts-flv-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let input = dir.appendingPathComponent("001.flv")
        try flv.write(to: input)
        let result = try FLVAudioRemuxer.remuxFile(input: input, outputDir: dir, baseName: "abc123")
        XCTAssertEqual(result.ext, "mp3")
        XCTAssertEqual(result.url.lastPathComponent, "abc123.remux.mp3")
        XCTAssertEqual(try Data(contentsOf: result.url), out)
    }

    func testFLVRemuxerUnsupportedAndInvalidInputs() {
        // Speex (SoundFormat 11) → unsupportedCodec
        let speex = makeFLVHeader() + makeFLVTag(type: 0x08, payload: [0xB2, 0x00, 0x01, 0x02])
        XCTAssertThrowsError(try FLVAudioRemuxer.remux(speex)) {
            XCTAssertEqual($0 as? FLVRemuxError, .unsupportedCodec)
        }
        // 非 FLV 头 → invalidHeader
        XCTAssertThrowsError(try FLVAudioRemuxer.remux(Data("not flv at all".utf8))) {
            XCTAssertEqual($0 as? FLVRemuxError, .invalidHeader)
        }
        // 只有 AAC sequence header 无帧 → noAudioFrames
        let seqOnly = makeFLVHeader() + makeFLVTag(type: 0x08, payload: [0xAF, 0x00, 0x12, 0x10])
        XCTAssertThrowsError(try FLVAudioRemuxer.remux(seqOnly)) {
            XCTAssertEqual($0 as? FLVRemuxError, .noAudioFrames)
        }
        // 只有视频 tag → noAudioFrames
        let videoOnly = makeFLVHeader() + makeFLVTag(type: 0x09, payload: [0x17, 0x00, 0x00, 0x00])
        XCTAssertThrowsError(try FLVAudioRemuxer.remux(videoOnly)) {
            XCTAssertEqual($0 as? FLVRemuxError, .noAudioFrames)
        }
    }

    func testAudioCacheManagerCleansRemuxCompanions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-remux-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = AudioCacheManager(root: root)
        let key = AudioCacheManager.cacheKey(title: "第1集", sub: "书")
        let good = Data([0x49, 0x44, 0x33, 0x04] + Array(repeating: 0x55, count: 2000))
        try good.write(to: cache.audioFile(key: key))
        let remux = cache.remuxFile(key: key, ext: "aac")
        try Data([0xFF, 0xF1, 0x50]).write(to: remux)
        XCTAssertTrue(FileManager.default.fileExists(atPath: remux.path))

        cache.removeAudioCache(key: key)
        XCTAssertFalse(FileManager.default.fileExists(atPath: remux.path))

        // prune：有效 .dat 的伴随文件保留，孤儿 .remux.* 清理
        let key2 = AudioCacheManager.cacheKey(title: "第2集", sub: "书")
        try good.write(to: cache.audioFile(key: key2))
        let keep = cache.remuxFile(key: key2, ext: "mp3")
        try Data([0xFF, 0xFB]).write(to: keep)
        let orphan = cache.remuxFile(key: "orphankey0000000", ext: "aac")
        try Data([0xFF, 0xF1]).write(to: orphan)
        _ = cache.pruneAudio()
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))

        cache.clearAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: keep.path))
    }

    func testBookChapterCacheReadWriteFreshAndSanitize() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ts-chapters-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = BookChapterCache(root: root, freshSeconds: 600)
        let items = [
            MediaItem(id: "a", name: "001.mp3", dir: false, size: 10, ext: "mp3"),
            MediaItem(id: "b", name: "002.flv", dir: false, size: 20, ext: "flv")
        ]
        XCTAssertTrue(cache.save(bookId: "s1|d1", items: items, now: 1_000_000))
        let fresh = cache.load(bookId: "s1|d1", now: 1_100_000)
        XCTAssertEqual(fresh?.items, items)
        XCTAssertEqual(fresh?.fresh, true)
        let stale = cache.load(bookId: "s1|d1", now: 1_000_000 + 600_001)
        XCTAssertEqual(stale?.items, items)
        XCTAssertEqual(stale?.fresh, false)

        // 损坏文件自动删除
        try Data("not json".utf8).write(to: cache.fileURL(bookId: "s1|bad"))
        XCTAssertNil(cache.load(bookId: "s1|bad"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.fileURL(bookId: "s1|bad").path))

        // 失效清理：不在现存书集合中的缓存清理
        XCTAssertTrue(cache.save(bookId: "s1|d2", items: items, now: 1_000_000))
        let removed = cache.sanitize(validBookIds: ["s1|d1"])
        XCTAssertEqual(removed, 1)
        XCTAssertNotNil(cache.load(bookId: "s1|d1"))
        XCTAssertNil(cache.load(bookId: "s1|d2"))
    }

    func testBookResumeLocatorPrioritiesAndVolumeCompatibility() {
        let items = [
            MediaItem(id: "i1", name: "001.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "i2", name: "002.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "i3", name: "003.flv", dir: false, ext: "flv")
        ]
        let book = Book(
            sourceId: "s1", dirId: "d-parent", dirPath: "音书/有声/书",
            folderName: "书", title: "书",
            volumeDirs: [BookVolume(dirId: "d-v1", dirPath: "音书/有声/书/1-400", name: "1-400", trackCount: 2)]
        )

        // 1) 正在播此书（分卷 dirId 也命中）
        let context = BookResumeLocator.PlaybackContext(
            sourceId: "s1", dirId: "d-v1", folderName: "书", queue: items, queueIndex: 1
        )
        let playing = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: [:], context: context)
        XCTAssertEqual(playing?.index, 1)
        XCTAssertEqual(playing?.item.id, "i2")
        XCTAssertEqual(playing?.isCurrentlyPlaying, true)

        // 2) 队列快照命中（分卷 dirId），当前在别的来源
        let q = QueueSnapshot(srcId: "s1", folder: "1-400", idx: 2, dirId: "d-v1", dirPath: "音书/有声/书/1-400", items: items)
        let queued = BookResumeLocator.locate(
            book: book, items: items, queue: q, recent: [], pos: [:],
            context: BookResumeLocator.PlaybackContext(sourceId: "s2")
        )
        XCTAssertEqual(queued?.index, 2)
        XCTAssertEqual(queued?.isCurrentlyPlaying, false)

        // 3) 换听别的书后回来：recent + pos 中 at 最新的一集
        let pos = [
            "s1|i1": ProgressEntry(t: 100, d: 1000, at: 1000, finished: false),
            "s1|i2": ProgressEntry(t: 300, d: 1000, at: 3000, finished: false)
        ]
        let recent = [
            RecentEntry(key: "s1|i2", name: "002.mp3", id: "i2", path: "", srcId: "s1", srcName: "夸克", folder: "书", dirId: "d-v1", dirPath: "音书/有声/书/1-400", at: 3200)
        ]
        let latest = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: recent, pos: pos)
        XCTAssertEqual(latest?.index, 1)
        XCTAssertEqual(latest?.progress?.t, 300)

        // 4) 已听完且有下一集 → 顺延下一集
        var finishedPos = pos
        finishedPos["s1|i2"] = ProgressEntry(t: 1000, d: 1000, at: 4000, finished: true)
        let next = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: finishedPos)
        XCTAssertEqual(next?.index, 2)
        XCTAssertEqual(next?.item.id, "i3")

        // 5) 最后一集已听完 → 仍定位最后一集
        finishedPos["s1|i3"] = ProgressEntry(t: 1000, d: 1000, at: 5000, finished: true)
        let last = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: finishedPos)
        XCTAssertEqual(last?.index, 2)

        // 6) 无任何记录 / 空章节 / 其它来源队列
        XCTAssertNil(BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: [:]))
        XCTAssertNil(BookResumeLocator.locate(book: book, items: [], queue: nil, recent: [], pos: pos))
        let otherQueue = QueueSnapshot(srcId: "s2", folder: "书", idx: 0, dirId: "d-other", dirPath: "", items: items)
        XCTAssertNil(BookResumeLocator.locate(book: book, items: items, queue: otherQueue, recent: [], pos: [:]))

        // matches：书目录 / 分卷目录 / 书名 / 分卷名命中，其它来源或其它书 false
        XCTAssertTrue(BookResumeLocator.matches(book: book, srcId: "s1", dirId: "d-parent"))
        XCTAssertTrue(BookResumeLocator.matches(book: book, srcId: "s1", dirId: "d-v1"))
        XCTAssertTrue(BookResumeLocator.matches(book: book, srcId: "s1", dirId: nil, folderName: "书"))
        XCTAssertTrue(BookResumeLocator.matches(book: book, srcId: "s1", dirId: nil, folderName: "1-400"))
        XCTAssertFalse(BookResumeLocator.matches(book: book, srcId: "s2", dirId: "d-v1"))
        XCTAssertFalse(BookResumeLocator.matches(book: book, srcId: "s1", dirId: "d-other", folderName: "别的书"))

        // 7) 进度索引保留原 lookupProgress 的后缀兜底（来源重建 / srcId 变化）
        let oldSrcPos = ["sOLD|i2": ProgressEntry(t: 240, d: 1000, at: 9000, finished: false)]
        let suffix = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: oldSrcPos)
        XCTAssertEqual(suffix?.index, 1)
        XCTAssertEqual(suffix?.progress?.t, 240)
        // 精确键优先于后缀兜底
        let mixedPos = [
            "sOLD|i2": ProgressEntry(t: 10, d: 1000, at: 9000, finished: false),
            "s1|i2": ProgressEntry(t: 250, d: 1000, at: 100, finished: false)
        ]
        let exact = BookResumeLocator.locate(book: book, items: items, queue: nil, recent: [], pos: mixedPos)
        XCTAssertEqual(exact?.progress?.t, 250)
    }

    func testCustomCoverSourceAndFallbackPaths() throws {
        XCTAssertEqual(CoverSource.custom.rawValue, "custom")
        XCTAssertEqual(CoverSource.custom.displayName, "自定义封面")
        for raw in ["directory", "ximalaya", "qingting", "weread", "douban", "baike", "sogou", "bing", "vector"] {
            XCTAssertNotNil(CoverSource(rawValue: raw), "旧 rawValue 必须兼容: \(raw)")
        }
        let json = try JSONEncoder().encode(CoverSource.custom)
        XCTAssertEqual(try JSONDecoder().decode(CoverSource.self, from: json), .custom)

        let bookId = "s1|d-1"
        let name = CustomCoverStore.fileName(bookId: bookId, timestampMs: 1_700_000_000_123)
        XCTAssertEqual(name, CustomCoverStore.filePrefix(bookId: bookId) + "-1700000000123.jpg")
        XCTAssertEqual(name.count, 12 + 1 + 13 + 4)
        XCTAssertTrue(CustomCoverStore.isManagedFileName(name))
        XCTAssertFalse(CustomCoverStore.isManagedFileName("abc-123.jpg"))
        XCTAssertFalse(CustomCoverStore.isManagedFileName("screenshot.png"))
        XCTAssertFalse(CustomCoverStore.isManagedFileName("zzzzzzzzzzzz-123.jpg"))

        let root = URL(fileURLWithPath: "/tmp/container-UUID", isDirectory: true)
        let oldURL = "file:///var/mobile/Containers/Data/Application/OLD-UUID/Library/Application%20Support/TingShu/custom_covers/\(name)"
        let urls = CustomCoverStore.fallbackFileURLs(coverURL: oldURL, supportRoot: root)
        XCTAssertEqual(urls.map { $0.lastPathComponent }, [name, name])
        XCTAssertEqual(urls[0].deletingLastPathComponent().lastPathComponent, CustomCoverStore.customDirName)
        XCTAssertEqual(urls[1].deletingLastPathComponent().lastPathComponent, CustomCoverStore.libraryDirName)
        XCTAssertEqual(CustomCoverStore.fallbackFileName(for: oldURL), name)

        // 远程链接 / 空串 / 非图片本地路径不参与本地回退
        XCTAssertTrue(CustomCoverStore.fallbackFileURLs(coverURL: "https://img.example.com/a.jpg", supportRoot: root).isEmpty)
        XCTAssertTrue(CustomCoverStore.fallbackFileURLs(coverURL: "", supportRoot: root).isEmpty)
        XCTAssertTrue(CustomCoverStore.fallbackFileURLs(coverURL: "file:///tmp/not-image.txt", supportRoot: root).isEmpty)
    }

    func testQuarkPagePlannerConcurrentPlanAndMergeOrder() {
        typealias Planner = QuarkClient.QuarkPagePlanner
        XCTAssertEqual(Planner.plan(total: 1268, pageSize: 200, firstCount: 200), .concurrent(pages: [2, 3, 4, 5, 6, 7]))
        XCTAssertEqual(Planner.plan(total: 400, pageSize: 200, firstCount: 200), .concurrent(pages: [2]))
        XCTAssertEqual(Planner.plan(total: 200, pageSize: 200, firstCount: 200), .none)
        XCTAssertEqual(Planner.plan(total: 150, pageSize: 200, firstCount: 150), .none)
        XCTAssertEqual(Planner.plan(total: -1, pageSize: 200, firstCount: 200), .serial)
        XCTAssertEqual(Planner.plan(total: 0, pageSize: 200, firstCount: 200), .serial)
        XCTAssertEqual(Planner.plan(total: 0, pageSize: 200, firstCount: 50), .none)

        let first = [MediaItem(id: "p1", name: "001.mp3", dir: false, ext: "mp3")]
        let pages: [Int: [MediaItem]] = [
            3: [MediaItem(id: "p3", name: "003.mp3", dir: false, ext: "mp3")],
            2: [MediaItem(id: "p2", name: "002.mp3", dir: false, ext: "mp3")]
        ]
        let merged = Planner.merge(pageSize: 200, first: first, pages: pages, totalPages: 3)
        XCTAssertEqual(merged.map { $0.id }, ["p1", "p2", "p3"])
    }

    // MARK: - 阶段 E 修复：扩展格式 MIME / 魔数 / 文本错误体识别

    func testPhaseEAudioMagicCoversRareFormatsAndRelaxedFLV() {
        XCTAssertEqual(AudioMagic.sniff(Data("FLV".utf8) + Data([0x05]) + Data(repeating: 0, count: 8)), .flv)
        XCTAssertEqual(AudioMagic.sniff(Data("wvpk".utf8) + Data(repeating: 0, count: 8)), .wv)
        XCTAssertEqual(AudioMagic.sniff(Data("MP+".utf8) + Data(repeating: 0, count: 9)), .mpc)
        XCTAssertEqual(AudioMagic.sniff(Data("MPCK".utf8) + Data(repeating: 0, count: 8)), .mpc)
        XCTAssertEqual(AudioMagic.sniff(Data("TTA1".utf8) + Data(repeating: 0, count: 8)), .tta)
        XCTAssertEqual(AudioMagic.sniff(Data("DSD ".utf8) + Data(repeating: 0, count: 8)), .dsf)
        XCTAssertEqual(AudioMagic.sniff(Data("FRM8".utf8) + Data(repeating: 0, count: 8)), .dff)
        XCTAssertEqual(AudioMagic.sniff(Data([0x0B, 0x77]) + Data(repeating: 0, count: 10)), .ac3)
        XCTAssertEqual(AudioMagic.sniff(Data([0x2E, 0x72, 0x61, 0xFD]) + Data(repeating: 0, count: 8)), .ra)
        XCTAssertEqual(AudioMagic.sniff(Data("MThd".utf8) + Data(repeating: 0, count: 8)), .mid)
        XCTAssertEqual(AudioMagic.sniff(Data([0x00, 0x00, 0x01, 0xBA]) + Data(repeating: 0, count: 8)), .mpg)
        XCTAssertEqual(AudioMagic.sniff(Data([0x00, 0x00, 0x01, 0xB3]) + Data(repeating: 0, count: 8)), .mpg)
        // FLV 版本 0/6 仍不认
        XCTAssertNil(AudioMagic.sniff(Data("FLV".utf8) + Data([0x00]) + Data(repeating: 0, count: 8)))
        XCTAssertNil(AudioMagic.sniff(Data("FLV".utf8) + Data([0x06]) + Data(repeating: 0, count: 8)))
    }

    func testPhaseELooksLikeTextErrorAndUnknownBinary() {
        XCTAssertTrue(AudioMagic.looksLikeTextError(Data("{\"code\":401}".utf8)))
        XCTAssertTrue(AudioMagic.looksLikeTextError(Data("  \n<!DOCTYPE html>".utf8)))
        XCTAssertTrue(AudioMagic.looksLikeTextError(Data("[{\"err\":1}]".utf8)))
        XCTAssertTrue(AudioMagic.looksLikeTextError(Data("HTTP/1.1 502 Bad Gateway".utf8)))
        // 二进制 / 冷门音频头 / 全零不是文本错误体
        XCTAssertFalse(AudioMagic.looksLikeTextError(Data([0x12, 0x34, 0x56, 0x78, 0x9A])))
        XCTAssertFalse(AudioMagic.looksLikeTextError(Data("ID3".utf8) + Data([0x04, 0x00])))
        XCTAssertFalse(AudioMagic.looksLikeTextError(Data(repeating: 0, count: 16)))
    }

    func testPhaseEAudioResponsePolicyAcceptsAllVideoContainers() {
        for type in ["video/x-f4v", "video/x-ms-wmv", "video/ogg", "video/x-flv", "video/webm", "video/mp2t"] {
            XCTAssertTrue(AudioResponsePolicy.isAcceptableContentType(type), type)
        }
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("text/html; charset=utf-8"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("application/json"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("image/png"))
        XCTAssertFalse(AudioResponsePolicy.isAcceptableContentType("font/woff2"))
    }

    // MARK: - 阶段 E 反馈 2：分集子目录归并 / 猫耳FM / Apple 播客 / 封面尺寸

    func testEpisodePartDirectoryNameClassificationAndMerge() async {
        for name in ["1", "12", "001", "第1集", "第12回", "第3话", "第4节", "第5段", "第6部分", "第7章", "EP01", "ep_02", "Episode 3"] {
            XCTAssertTrue(LibraryScanner.isEpisodePartDirectoryName(name), "应为分集: \(name)")
        }
        for name in ["我的26岁女房客", "书A", "音书", "有声", "封面", "12345", ""] {
            XCTAssertFalse(LibraryScanner.isEpisodePartDirectoryName(name), "不应为分集: \(name)")
        }
        // 不改 isVolumeDirectoryName 既有语义
        XCTAssertFalse(LibraryScanner.isVolumeDirectoryName("1"))
        XCTAssertFalse(LibraryScanner.isVolumeDirectoryName("1984"))

        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-book", name: "赘婿", dir: true)],
            "d-book": [
                MediaItem(id: "d-e1", name: "第1话", dir: true),
                MediaItem(id: "d-e2", name: "第2话", dir: true),
                MediaItem(id: "d-e3", name: "第3话", dir: true)
            ],
            "d-e1": [MediaItem(id: "a1", name: "001.flv", dir: false, size: 100, ext: "flv")],
            "d-e2": [MediaItem(id: "a2", name: "002.flv", dir: false, size: 100, ext: "flv")],
            "d-e3": [MediaItem(id: "a3", name: "003.flv", dir: false, size: 100, ext: "flv")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let merged = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(merged.books.count, 1)
        XCTAssertEqual(merged.books.first?.folderName, "赘婿")
        XCTAssertEqual(merged.books.first?.trackCount, 3)
        XCTAssertEqual(merged.books.first?.volumeDirs?.map { $0.name }, ["第1话", "第2话", "第3话"])

        // 单个分集子目录不得被误并（仍按子目录独立成书）
        let singleTree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-book", name: "赘婿", dir: true)],
            "d-book": [MediaItem(id: "d-e1", name: "第1话", dir: true)],
            "d-e1": [MediaItem(id: "a1", name: "001.flv", dir: false, size: 100, ext: "flv")]
        ]
        let single = await LibraryScanner(listing: FakeListing(tree: singleTree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(single.books.count, 1)
        XCTAssertEqual(single.books.first?.dirId, "d-e1")
        XCTAssertNil(single.books.first?.volumeDirs)

        // 刮削规划：≥2 个分集子目录折叠为父目录 1 条；单个分集子目录不折叠
        let crumbs = [
            ScrapePlanCrumb(id: "", name: "夸克", path: ""),
            ScrapePlanCrumb(id: "d-book", name: "赘婿", path: "音书/有声/赘婿")
        ]
        let plan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-book", currentName: "赘婿", currentPath: "音书/有声/赘婿",
            subfolders: [
                ScrapePlanFolder(id: "d-e1", name: "第1话", path: "音书/有声/赘婿/第1话"),
                ScrapePlanFolder(id: "d-e2", name: "第2话", path: "音书/有声/赘婿/第2话")
            ], breadcrumbs: crumbs)
        XCTAssertEqual(plan, [ScrapePlanTarget(id: "d-book", name: "赘婿", path: "音书/有声/赘婿")])

        let singlePlan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-book", currentName: "赘婿", currentPath: "音书/有声/赘婿",
            subfolders: [ScrapePlanFolder(id: "d-e1", name: "第1话", path: "音书/有声/赘婿/第1话")],
            breadcrumbs: crumbs)
        XCTAssertEqual(singlePlan.map { $0.id }, ["d-e1"])
    }

    func testVolumeRangeEndSuffixMergesFourPartsAndScrapePlanner() async {
        for name in ["1~400", "401~800", "801~1200", "1201~1509end", "1201-1509END", "1201~1509 完", "801-1200[全集]"] {
            XCTAssertTrue(LibraryScanner.isVolumeDirectoryName(name), "应为分卷: \(name)")
        }
        for name in ["80-90年代", "1509end", "1201~1509ending"] {
            XCTAssertFalse(LibraryScanner.isVolumeDirectoryName(name), "不应为分卷: \(name)")
        }

        let volumeNames = ["1~400", "401~800", "801~1200", "1201~1509end"]
        var tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-ys", name: "音书", dir: true)],
            "d-ys": [MediaItem(id: "d-yousheng", name: "有声", dir: true)],
            "d-yousheng": [MediaItem(id: "d-nv", name: "我的26岁女房客", dir: true)],
            "d-nv": volumeNames.enumerated().map { idx, n in
                MediaItem(id: "d-v\(idx + 1)", name: n, dir: true)
            }
        ]
        for idx in 1...4 {
            tree["d-v\(idx)"] = [MediaItem(id: "a\(idx)", name: "第\(idx).flv", dir: false, size: 100, ext: "flv")]
        }
        let source = Source(id: "s1", type: .webdav, name: "源")
        let merged = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(merged.books.count, 1)
        let book = merged.books[0]
        XCTAssertEqual(book.folderName, "我的26岁女房客")
        XCTAssertEqual(book.trackCount, 4)
        XCTAssertEqual(book.volumeDirs?.map { $0.name }, volumeNames)
        XCTAssertEqual(book.dirId, "d-nv")

        // 刮削规划：父目录 4 个分卷子目录 → 只返回父目录 1 条
        let crumbs = [
            ScrapePlanCrumb(id: "", name: "夸克", path: ""),
            ScrapePlanCrumb(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")
        ]
        let parentPlan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-nv", currentName: "我的26岁女房客",
            currentPath: "音书/有声/我的26岁女房客",
            subfolders: volumeNames.enumerated().map { idx, n in
                ScrapePlanFolder(id: "d-v\(idx + 1)", name: n, path: "音书/有声/我的26岁女房客/" + n)
            },
            breadcrumbs: crumbs
        )
        XCTAssertEqual(parentPlan, [ScrapePlanTarget(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")])

        // 面包屑在最后一个分卷内且无子目录 → 回退到父书目录
        let insidePlan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-v4", currentName: "1201~1509end",
            currentPath: "音书/有声/我的26岁女房客/1201~1509end",
            subfolders: [],
            breadcrumbs: crumbs + [
                ScrapePlanCrumb(id: "d-v4", name: "1201~1509end", path: "音书/有声/我的26岁女房客/1201~1509end")
            ]
        )
        XCTAssertEqual(insidePlan, [ScrapePlanTarget(id: "d-nv", name: "我的26岁女房客", path: "音书/有声/我的26岁女房客")])

        // /音书/有声/ 分类目录并列多本书名不得误并
        let categoryTree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-ys", name: "音书", dir: true)],
            "d-ys": [MediaItem(id: "d-yousheng", name: "有声", dir: true)],
            "d-yousheng": [
                MediaItem(id: "d-bookA", name: "书A", dir: true),
                MediaItem(id: "d-bookB", name: "书B", dir: true)
            ],
            "d-bookA": [MediaItem(id: "x1", name: "1.mp3", dir: false, ext: "mp3")],
            "d-bookB": [MediaItem(id: "y1", name: "1.mp3", dir: false, ext: "mp3")]
        ]
        let category = await LibraryScanner(listing: FakeListing(tree: categoryTree)).scan(
            root: LibraryRoot(id: "r2", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(category.books.map { $0.folderName }, ["书A", "书B"])
        XCTAssertTrue(category.books.allSatisfy { $0.volumeDirs == nil })
    }

    func testSeasonVolumeBookMergesIntoSingleBookAndScrapeTarget() async {
        let seasonNames = ["第1季", "第4季-书简湖问心局", "第5季-少年向远方", "花絮小剧场"]
        var tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-ys", name: "音书", dir: true)],
            "d-ys": [MediaItem(id: "d-yousheng", name: "有声", dir: true)],
            "d-yousheng": [MediaItem(id: "d-jl", name: "剑来有声书1-7季", dir: true)],
            "d-jl": seasonNames.enumerated().map { idx, n in
                MediaItem(id: "d-s\(idx + 1)", name: n, dir: true)
            }
        ]
        for idx in 1...4 {
            tree["d-s\(idx)"] = [MediaItem(id: "a\(idx)", name: "第\(idx).mp3", dir: false, size: 100, ext: "mp3")]
        }
        let source = Source(id: "s1", type: .webdav, name: "源")
        let merged = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(merged.books.count, 1)
        let book = merged.books[0]
        XCTAssertEqual(book.folderName, "剑来有声书1-7季")
        XCTAssertEqual(book.title, "剑来")
        XCTAssertEqual(book.trackCount, 4)
        XCTAssertEqual(Set((book.volumeDirs ?? []).map { $0.name }), Set(seasonNames))
        XCTAssertEqual(book.dirId, "d-jl")

        // 刮削规划：父目录 4 个子目录 → 只返回父目录 1 条
        let crumbs = [
            ScrapePlanCrumb(id: "", name: "夸克", path: ""),
            ScrapePlanCrumb(id: "d-jl", name: "剑来有声书1-7季", path: "音书/有声/剑来有声书1-7季")
        ]
        let plan = ScrapeTargetPlanner.plan(
            sourceId: "s1", currentId: "d-jl", currentName: "剑来有声书1-7季",
            currentPath: "音书/有声/剑来有声书1-7季",
            subfolders: seasonNames.enumerated().map { idx, n in
                ScrapePlanFolder(id: "d-s\(idx + 1)", name: n, path: "音书/有声/剑来有声书1-7季/" + n)
            },
            breadcrumbs: crumbs
        )
        XCTAssertEqual(plan, [ScrapePlanTarget(id: "d-jl", name: "剑来有声书1-7季", path: "音书/有声/剑来有声书1-7季")])

        // /音书/有声/ 分类目录并列多本书名不得误并
        let categoryTree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-ys", name: "音书", dir: true)],
            "d-ys": [MediaItem(id: "d-yousheng", name: "有声", dir: true)],
            "d-yousheng": [
                MediaItem(id: "d-jl", name: "剑来有声书1-7季", dir: true),
                MediaItem(id: "d-zx", name: "赘婿", dir: true)
            ],
            "d-jl": [MediaItem(id: "j1", name: "1.mp3", dir: false, ext: "mp3")],
            "d-zx": [MediaItem(id: "x1", name: "1.mp3", dir: false, ext: "mp3")]
        ]
        let category = await LibraryScanner(listing: FakeListing(tree: categoryTree)).scan(
            root: LibraryRoot(id: "r2", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(Set(category.books.map { $0.folderName }), Set(["剑来有声书1-7季", "赘婿"]))
        XCTAssertTrue(category.books.allSatisfy { $0.volumeDirs == nil })

        // 书名清洗与候选
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("剑来有声书1-7季"), "剑来")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("鬼吹灯有声读物"), "鬼吹灯")
        XCTAssertEqual(ScrapeNaming.cleanBookTitle("明朝那些事儿有声书【转存即听】"), "明朝那些事儿")
        XCTAssertEqual(ScrapeNaming.parseName("剑来有声书1-7季").title, "剑来")
        XCTAssertEqual(ScrapeNaming.nameCandidates("剑来有声书1-7季").first, "剑来")
    }

    func testMissevanAndPodcastParsingCoverSizesAndSources() throws {
        let mv = """
        {"success":true,"info":{"Datas":[{"id":20948,"name":"赘婿广播剧","cover":"https://static.maoercdn.com/dramacovers/a.jpg","abstract":"<p>简介</p>","author":"制作组甲","type_name":"广播剧","catalog_name":"中文广播剧","serialize":true,"view_count":237558,"episodes":[{"id":1,"name":"第一期"},{"id":2,"name":"第二期"}]}]}}
        """
        let mhits = AudiobookScraper.parseMissevan(Data(mv.utf8))
        XCTAssertEqual(mhits.count, 1)
        XCTAssertEqual(mhits.first?.source, .missevan)
        XCTAssertEqual(mhits.first?.title, "赘婿广播剧")
        XCTAssertEqual(mhits.first?.narrator, "制作组甲")
        XCTAssertEqual(mhits.first?.category, "中文广播剧")
        XCTAssertEqual(mhits.first?.coverURL, "https://static.maoercdn.com/dramacovers/a.jpg")
        XCTAssertEqual(mhits.first?.trackCount, 2)
        XCTAssertEqual(mhits.first?.playCount, 237558)
        XCTAssertEqual(mhits.first?.finished, false)
        XCTAssertEqual(mhits.first?.albumId, "20948")
        XCTAssertEqual(
            AudiobookScraper.selectMissevan(mhits + [AudiobookHit(source: .missevan, title: "别的剧")], query: "赘婿广播剧")?.title,
            "赘婿广播剧"
        )

        let pc = """
        {"resultCount":2,"results":[{"collectionName":"赘婿 有声书","artistName":"主播乙","artworkUrl100":"https://is1.mzstatic.com/image/thumb/a/100x100bb.jpg","trackCount":120,"primaryGenreName":"Arts","collectionId":1543565505},{"collectionName":"别的","artistName":"x","artworkUrl600":"https://is1.mzstatic.com/image/thumb/b/600x600bb.jpg","trackCount":3,"primaryGenreName":"Books"}]}
        """
        let phits = AudiobookScraper.parsePodcast(Data(pc.utf8))
        XCTAssertEqual(phits.count, 2)
        XCTAssertEqual(phits.first?.source, .podcast)
        XCTAssertEqual(phits.first?.title, "赘婿 有声书")
        XCTAssertEqual(phits.first?.author, "主播乙")
        XCTAssertEqual(phits.first?.coverURL, "https://is1.mzstatic.com/image/thumb/a/600x600bb.jpg")
        XCTAssertEqual(phits.first?.trackCount, 120)
        XCTAssertEqual(phits.first?.category, "Arts")
        XCTAssertEqual(AudiobookScraper.selectPodcast(phits, query: "赘婿 有声书")?.author, "主播乙")

        // 图尺寸升级：豆瓣 s/m → l、iTunes 100x100bb → 600x600bb；旧规则保持
        XCTAssertEqual(
            AudiobookScraper.normalizeCoverURL("https://img3.doubanio.com/view/subject/s/public/s29203200.jpg"),
            "https://img3.doubanio.com/view/subject/l/public/s29203200.jpg"
        )
        XCTAssertEqual(
            AudiobookScraper.normalizeCoverURL("https://img3.doubanio.com/view/subject/m/public/s29203200.jpg"),
            "https://img3.doubanio.com/view/subject/l/public/s29203200.jpg"
        )
        XCTAssertEqual(
            AudiobookScraper.normalizeCoverURL("https://is1.mzstatic.com/image/thumb/a/100x100bb.jpg"),
            "https://is1.mzstatic.com/image/thumb/a/600x600bb.jpg"
        )
        XCTAssertEqual(AudiobookScraper.normalizeCoverURL("//a.xmcdn.com/x.jpg!op_type=3"), "https://a.xmcdn.com/x.jpg")

        // 新 CoverSource：rawValue 编解码与显示名
        XCTAssertEqual(CoverSource(rawValue: "missevan"), .missevan)
        XCTAssertEqual(CoverSource(rawValue: "podcast"), .podcast)
        XCTAssertEqual(CoverSource.missevan.displayName, "猫耳FM")
        XCTAssertEqual(CoverSource.podcast.displayName, "Apple 播客")
        XCTAssertEqual(try JSONDecoder().decode(CoverSource.self, from: JSONEncoder().encode(CoverSource.missevan)), .missevan)
        XCTAssertEqual(try JSONDecoder().decode(CoverSource.self, from: JSONEncoder().encode(CoverSource.podcast)), .podcast)
    }

    func testCoverScraperMissevanAndPodcastChain() async {
        let probe = ProviderProbe()
        probe.missevanHit = AudiobookHit(
            source: .missevan, title: "赘婿", narrator: "制作组甲", desc: "猫耳简介",
            category: "中文广播剧", coverURL: "https://img.example.com/me.jpg", trackCount: 3
        )
        probe.wereadHit = AudiobookHit(source: .weread, title: "赘婿", author: "愤怒的香蕉")
        let out1 = await makeCoverScraper(probe).scrape(book: Book(sourceId: "s1", dirId: "d1", folderName: "赘婿", title: "赘婿"))
        XCTAssertEqual(out1.coverSource, .missevan)
        XCTAssertEqual(out1.coverURL, "https://img.example.com/me.jpg")
        XCTAssertEqual(out1.narrator, "制作组甲")
        XCTAssertEqual(out1.author, "愤怒的香蕉")
        XCTAssertEqual(out1.metaSource, "missevan")
        XCTAssertEqual(out1.category, "中文广播剧")
        XCTAssertEqual(probe.ximalayaCalls, 1)
        XCTAssertEqual(probe.missevanCalls, 1)
        XCTAssertEqual(probe.qingtingCalls, 0)
        XCTAssertEqual(probe.wereadCalls, 1)
        XCTAssertEqual(probe.podcastCalls, 0)
        XCTAssertEqual(probe.baikeCalls, 0)

        // 主链全空 → 微信读书 / 豆瓣无 → Apple 播客补封面（在百度百科之前）
        let probe2 = ProviderProbe()
        probe2.podcastHit = AudiobookHit(
            source: .podcast, title: "赘婿", author: "主播乙",
            category: "Arts", coverURL: "https://img.example.com/pod.jpg", trackCount: 10
        )
        let out2 = await makeCoverScraper(probe2).scrape(book: Book(sourceId: "s1", dirId: "d2", folderName: "赘婿", title: "赘婿"))
        XCTAssertEqual(out2.coverSource, .podcast)
        XCTAssertEqual(out2.coverURL, "https://img.example.com/pod.jpg")
        XCTAssertEqual(out2.author, "主播乙")
        XCTAssertEqual(out2.category, "Arts")
        XCTAssertEqual(out2.metaSource, "podcast")
        XCTAssertEqual(probe2.missevanCalls, 1)
        XCTAssertEqual(probe2.qingtingCalls, 1)
        XCTAssertEqual(probe2.podcastCalls, 1)
        XCTAssertEqual(probe2.baikeCalls, 0)
    }

    // MARK: - 阶段 F：书名清洗 / 候选 / 匹配 / Cookie 容错（137 目录真实命名）

    func testCleanBookTitleRealFolderNames() {
        let cases: [(String, String)] = [
            ("魔道祖师｜猫耳FM出品｜北斗企鹅工作室", "魔道祖师"),
            ("猎罪者（付费版）丨紫襟", "猎罪者"),
            ("藏地密码｜何马著｜紫襟演播", "藏地密码"),
            ("圣斗士星矢(合集)", "圣斗士星矢"),
            ("明朝那些事儿有声书【转存即听】", "明朝那些事儿"),
            ("藏地密码｜何马著｜艾宝良播讲", "藏地密码"),
            ("[有声小说]赘婿【愤怒的香蕉著，剧舞吧雅居播讲】持续更新", "赘婿"),
            ("盗墓笔记｜南派三叔｜演播周建龙｜", "盗墓笔记"),
            ("牧神记丨宅猪丨领先声创", "牧神记"),
            ("康熙大帝｜二月河｜纪涵邦(1)", "康熙大帝"),
            ("剑来有声书1-7季", "剑来"),
            ("大明锦衣卫(锦衣镇山河)丨历史悬疑多人剧", "大明锦衣卫"),
            ("黑道悲情【1-2部】【作者：孔二狗】【周建龙播讲】(1)", "黑道悲情"),
            ("法相仙途（修仙巨作）", "法相仙途"),
            ("年餘慶 有声剧 全1479集", "年餘慶"),
            ("L龙族@沈念如&云天河播讲（多人剧）699", "L龙族"),
            ("斗罗大陆4终极斗罗", "斗罗大陆4终极斗罗"),
            ("酒神(阴阳冕)【作者：唐家三少 主播：紫月】", "酒神"),
            ("麻衣神算子【作者：骑马钓鱼 主播：紫襟】", "麻衣神算子"),
            ("诛仙-有声小说全集", "诛仙"),
            ("星辰变丨我吃西红柿丨喜道公子", "星辰变"),
            ("鬼吹灯有声读物", "鬼吹灯"),
            ("民调局异闻录之勉传《两汉风云》丨小川说书", "民调局异闻录之勉传"),
            ("坏蛋是怎样炼成的｜六道｜演播家鑫", "坏蛋是怎样炼成的"),
            ("卑鄙的圣人：曹操（文涛版）", "卑鄙的圣人：曹操"),
            ("茅山后裔1-6部【作者：大力金刚掌 主播：青雪】", "茅山后裔"),
            ("将夜｜玄幻文｜酸闲人田不辣播讲", "将夜"),
            ("余罪：我的刑侦笔记", "余罪：我的刑侦笔记"),
            ("官神丨何常在丨呵壁问天", "官神"),
            ("大主宰【作者：天蚕土豆 主播：原野】", "大主宰"),
            ("《我的26岁女房客》著：超级大坦克科比 播：头陀渊 1013集完", "我的26岁女房客"),
            ("黄金瞳丨播讲-刘忙", "黄金瞳"),
            ("斗罗大陆3龙王传说", "斗罗大陆3龙王传说"),
            ("龙族（有声的紫襟）", "龙族"),
            ("莽荒纪｜我吃西红柿｜流逝演播", "莽荒纪"),
            ("斗破苍穹【暮玖Ayla】（完本）", "斗破苍穹"),
            ("希蕊电台全集", "希蕊电台"),
            ("斗罗大陆2绝世唐门", "斗罗大陆2绝世唐门"),
            ("G 丨诡-秘-之-主丨8082 丨多人有声剧丨西方奇幻克苏鲁【52】", "诡秘之主"),
            ("大主宰丨天蚕土豆丨原野", "大主宰"),
            ("鬼吹灯｜天下霸唱｜周建龙播讲", "鬼吹灯"),
            ("最强兵王｜福海｜播讲北冥出品", "最强兵王"),
            ("簪中录【作者：侧侧轻寒 主播：清灵】", "簪中录"),
            ("卑鄙的圣人：曹操", "卑鄙的圣人：曹操"),
            ("陈二狗的妖孽人生2丨烽火戏诸侯丨我影随风.馨儿", "陈二狗的妖孽人生2"),
            ("探龙丨紫襟演播", "探龙"),
            ("罪全书（十宗罪系列）有声剧300篇+小说7册全收藏版", "罪全书"),
            ("《择天记》著：猫腻 播：梁小渔 1509集完", "择天记"),
            ("豆豆长篇三部曲丨背叛、天幕红尘、遥远的救世主", "豆豆长篇三部曲"),
            ("盘龙丨上译忠臣丨大灰狼", "盘龙"),
            ("凡人修仙传仙界篇丨忘语丨大灰狼", "凡人修仙传仙界篇"),
            ("阴间神探", "阴间神探"),
            ("麻衣神算子丨骑马钓鱼丨紫襟播讲", "麻衣神算子"),
            ("封神演义丨凯叔", "封神演义"),
            ("大秦帝国完整版｜孙皓晖原著", "大秦帝国"),
            ("天命赊刀人丨困的睡不着丨紫襟", "天命赊刀人"),
            ("雍正皇帝｜周正龙演播｜", "雍正皇帝"),
            ("盗墓笔记 青雪版 8部全+沙海+藏海花+特别篇 128k+320k高清珍藏版+WMA格式+在线听", "盗墓笔记")
        ]
        XCTAssertEqual(cases.count, 58)
        for (raw, expected) in cases {
            XCTAssertEqual(ScrapeNaming.cleanBookTitle(raw), expected, "raw=\(raw)")
        }
    }

    func testScrapeNamingCandidatesAliasesAndParsedCredits() {
        XCTAssertTrue(ScrapeNaming.nameCandidates("L龙族@沈念如&云天河播讲（多人剧）699").contains("龙族"))
        XCTAssertTrue(ScrapeNaming.nameCandidates("大明锦衣卫(锦衣镇山河)丨历史悬疑多人剧").contains("锦衣镇山河"))
        XCTAssertTrue(ScrapeNaming.nameCandidates("民调局异闻录之勉传《两汉风云》丨小川说书").contains("两汉风云"))
        XCTAssertEqual(ScrapeNaming.nameCandidates("【精品】斗破苍穹 第2季-有声书").first, "斗破苍穹")
        XCTAssertEqual(ScrapeNaming.nameCandidates("剑来有声书1-7季").first, "剑来")

        let a = ScrapeNaming.parseName("藏地密码｜何马著｜紫襟演播")
        XCTAssertEqual(a.author, "何马")
        XCTAssertEqual(a.narrator, "紫襟")
        XCTAssertEqual(a.title, "藏地密码")

        let b = ScrapeNaming.parseName("大主宰【作者：天蚕土豆 主播：原野】")
        XCTAssertEqual(b.author, "天蚕土豆")
        XCTAssertEqual(b.narrator, "原野")
    }

    func testTitleMatchKeyHandlesZhiPrefixAndAnagram() {
        XCTAssertGreaterThan(AudiobookScraper.titleMatchScore(title: "凡人修仙传之仙界篇", query: "凡人修仙传仙界篇"), 0)
        XCTAssertGreaterThan(AudiobookScraper.titleMatchScore(title: "蕊希电台", query: "希蕊电台"), 0)
        let hit = AudiobookHit(source: .ximalaya, title: "凡人修仙传之仙界篇", trackCount: 1672)
        XCTAssertNotNil(AudiobookScraper.selectXimalaya([hit], query: "凡人修仙传仙界篇"))
    }

    func testNormalizeCookieMultilineAndQuotes() {
        XCTAssertEqual(Source.normalizeCookie("a=1\nb=2"), "a=1; b=2")
        XCTAssertEqual(Source.normalizeCookie("\"a=1; b=2\""), "a=1; b=2")
        XCTAssertEqual(Source.normalizeCookie("a=1; b=2;"), "a=1; b=2")
        let multiLine = "Co" + "okie: " + "k1=v1" + "\nsecond line"
        XCTAssertEqual(Source.normalizeCookie(multiLine), "k1=v1")
    }

    // MARK: - 137 Cookie 解析（表驱动；夹具只取 NAS 配置里的键名，值全部为合成占位）

    private static let cookie137Keys: [String] = [
        "b-user-id", "_UP_A4A_11_", "_qk_bx_ck_v1", "_c_WBKFRo", "__wpkreporterwid_",
        "__kps", "__ktd", "__uid", "__sdid", "isg", "tfstk", "__pus", "__kp", "ctoken",
        "web-grey-id", "web-grey-id.sig", "grey-id", "grey-id.sig", "isQuark", "isQuark.sig", "__puus"
    ]

    private static let cookie137Pairs: [String] = cookie137Keys.enumerated().map {
        "\($1)=v\(String(format: "%02d", $0))"
    }

    func testNormalizeCookie137TableDriven() {
        let pairs = Self.cookie137Pairs
        let keys = Self.cookie137Keys
        XCTAssertEqual(pairs.count, 21)
        let joined = pairs.joined(separator: "; ")

        let perLine = pairs.joined(separator: "\n")
        let tabbed = keys.enumerated().map { "\($1)\tv\(String(format: "%02d", $0))" }.joined(separator: "\n")
        let tableWithHeader = "Name\tValue\n" + tabbed
        let tableWithExtraColumns = "Name\tValue\tDomain\tPath\n" + keys.enumerated()
            .map { "\($1)\tv\(String(format: "%02d", $0))\t.quark.cn\t/" }.joined(separator: "\n")
        var wrappedInputPairs = pairs
        wrappedInputPairs[0] = "\(keys[0])=v00par\nt2"
        let wrapped = wrappedInputPairs.joined(separator: "\n")
        let wrappedExpected = (["\(keys[0])=v00part2"] + Array(pairs.dropFirst(1))).joined(separator: "; ")
        let jsonArray = "[\"" + joined + "\"]"
        let jsonCookieField = "{\"cookie\":\"" + joined + "\"}"
        let jsonCookiesArray = "{\"cookies\":[\"" + joined + "\"]}"
        let cookiePrefixed = "Co" + "okie: " + joined
        let trailingNote = joined + "\n说明：以上内容从浏览器开发者工具复制，仅供参考"
        let fullWidth = joined.replacingOccurrences(of: ";", with: "；")
            .replacingOccurrences(of: "=", with: "＝")

        let cases: [(name: String, input: String, expected: String)] = [
            ("单行", joined, joined),
            ("单行尾分号", joined + ";", joined),
            ("逐行", perLine, joined),
            ("Tab 表格", tabbed, joined),
            ("Tab 表格含表头", tableWithHeader, joined),
            ("Tab 表格含额外列", tableWithExtraColumns, joined),
            ("折行续接", wrapped, wrappedExpected),
            ("JSON 字符串数组", jsonArray, joined),
            ("JSON cookie 字段", jsonCookieField, joined),
            ("JSON cookies 数组", jsonCookiesArray, joined),
            ("Cookie 前缀", cookiePrefixed, joined),
            ("尾随说明行", trailingNote, joined),
            ("全角分号等号", fullWidth, joined),
        ]
        for c in cases {
            XCTAssertEqual(Source.normalizeCookie(c.input), c.expected, c.name)
        }

        XCTAssertEqual(Source.normalizeCookie("{\"a\":\"1\",\"b\":\"2\"}"), "a=1; b=2")
        XCTAssertEqual(Source.normalizeCookie("a=1; a=2"), "a=2")
        XCTAssertEqual(Source.normalizeCookie("a=1; b=2;"), "a=1; b=2")
        XCTAssertEqual(Source.normalizeCookie(""), "")
    }

    func testCookie137KeyNamesAndFieldHint() {
        let joined = Self.cookie137Pairs.joined(separator: "; ")
        XCTAssertEqual(Source.cookieKeyNames(joined), Self.cookie137Keys)
        XCTAssertEqual(Source.cookieKeyNames("a=1\nb=2"), ["a", "b"])
        XCTAssertEqual(
            Source.cookieFieldHint(Self.cookie137Keys),
            "（解析到 21 个字段: b-user-id,_UP_A4A_11_,_qk_bx_ck_v1,_c_WBKFRo,__wpkreporterwid_…）"
        )
        XCTAssertEqual(Source.cookieFieldHint([]), "（解析到 0 个字段）")
    }

    // MARK: - 阶段 F 反馈：结构化解名 / 结构归并 / 手动刮削 / 手动合并

    private func reportCoverage(_ line: String) {
        if ProcessInfo.processInfo.environment["TS_COVERAGE_VERBOSE"] == "1" {
            FileHandle.standardError.write((line + "\n").data(using: .utf8)!)
        }
    }

    func testDirectoryNameParserSixFields() {
        let p1 = DirectoryNameParser.parse("猎罪者（付费版）丨紫襟")
        XCTAssertEqual(p1.bookCore, "猎罪者")
        XCTAssertEqual(p1.credit, "紫襟")
        XCTAssertNil(p1.volumeOrdinal)
        XCTAssertTrue(p1.noise.contains("付费版"))
        XCTAssertTrue(p1.isClean)

        let p2 = DirectoryNameParser.parse("猎罪者丨401-835丨完")
        XCTAssertEqual(p2.bookCore, "猎罪者")
        XCTAssertEqual(p2.episodeRange, EpisodeSpan(start: 401, end: 835))
        XCTAssertTrue(p2.finished)
        XCTAssertTrue(p2.isVolumeLike)

        let p3 = DirectoryNameParser.parse("1201~1509end")
        XCTAssertEqual(p3.episodeRange, EpisodeSpan(start: 1201, end: 1509))
        XCTAssertTrue(p3.finished)
        XCTAssertEqual(p3.bookCore, "")

        let p4 = DirectoryNameParser.parse("第4季-书简湖问心局")
        XCTAssertEqual(p4.volumeOrdinal, "第4季")
        XCTAssertEqual(p4.volumeIndex, 4)
        XCTAssertEqual(p4.sectionTitle, "书简湖问心局")
        XCTAssertEqual(p4.bookCore, "")

        let p5 = DirectoryNameParser.parse("①鬼吹灯之精绝古城")
        XCTAssertEqual(p5.volumeOrdinal, "①")
        XCTAssertEqual(p5.volumeIndex, 1)
        XCTAssertEqual(p5.sectionTitle, "鬼吹灯之精绝古城")
        XCTAssertEqual(p5.bookCore, "")

        let p6 = DirectoryNameParser.parse("《我的26岁女房客》著：超级大坦克科比 播：头陀渊 1013集完")
        XCTAssertEqual(p6.bookCore, "我的26岁女房客")
        XCTAssertTrue(p6.finished)
        XCTAssertTrue(p6.credit.contains("超级大坦克科比"))
        XCTAssertTrue(p6.credit.contains("头陀渊"))

        let p7 = DirectoryNameParser.parse("盗墓笔记 青雪版 8部全+沙海+藏海花+特别篇 128k+320k高清珍藏版+WMA格式+在线听")
        XCTAssertEqual(p7.bookCore, "盗墓笔记")
        XCTAssertTrue(p7.aliases.contains("沙海"))
        XCTAssertTrue(p7.aliases.contains("藏海花"))
        XCTAssertTrue(p7.noise.contains("青雪版"))
        XCTAssertFalse(p7.isVolumeLike)

        let p8 = DirectoryNameParser.parse("《鬼吹灯1》系列合集（旁白：有声的紫襟）天下霸唱著，领衔多人有声剧")
        XCTAssertEqual(p8.bookCore, "鬼吹灯")
        XCTAssertEqual(p8.volumeOrdinal, "1")
        XCTAssertTrue(p8.isCollectionPart)
        XCTAssertTrue(p8.isVolumeLike)

        let p9 = DirectoryNameParser.parse("探龙 _ 奇门遁甲，玄术江湖（001-350）")
        XCTAssertEqual(p9.bookCore, "探龙")
        XCTAssertEqual(p9.episodeRange, EpisodeSpan(start: 1, end: 350))
        XCTAssertTrue(p9.isVolumeLike)

        let p10 = DirectoryNameParser.parse("暑假特辑。魔法斗科学【01-07】")
        XCTAssertEqual(p10.volumeOrdinal, "暑假特辑")
        XCTAssertEqual(p10.episodeRange, EpisodeSpan(start: 1, end: 7))
        XCTAssertEqual(p10.sectionTitle, "魔法斗科学")
        XCTAssertTrue(p10.isVolumeLike)

        for name in ["剑来有声书1-7季", "320k高清合集", "圣斗士星矢 (1986)", "1984", "1"] {
            let info = DirectoryNameParser.parse(name)
            XCTAssertFalse(info.isVolumeLike, name)
        }
        XCTAssertEqual(DirectoryNameParser.parse("剑来有声书1-7季").bookCore, "剑来")
        XCTAssertFalse(DirectoryNameParser.parse("剑来有声书1-7季").finished)
        XCTAssertTrue(DirectoryNameParser.parse("剑来有声书1-7季").isClean)
        XCTAssertTrue(DirectoryNameParser.parse("第1话").isEpisodePart)
        XCTAssertFalse(LibraryScanner.isVolumeDirectoryName("第1话"))
        XCTAssertTrue(LibraryScanner.isEpisodePartDirectoryName("第1话"))
        // 集区间空端（结局/尾声）
        let openEnded = DirectoryNameParser.parse("莽荒纪｜801-结局｜")
        XCTAssertEqual(openEnded.bookCore, "莽荒纪")
        XCTAssertEqual(openEnded.episodeRange, EpisodeSpan(start: 801, end: nil))
        XCTAssertTrue(openEnded.isVolumeLike)
    }

    func testCorpus137StructuredCoverage() {
        let names = FolderCorpus137.allNames
        XCTAssertEqual(names.count, FolderCorpus137.totalNameCount)
        var unclean: [String] = []
        var coreMismatch: [(String, String, String)] = []
        for name in FolderCorpus137.books.map({ $0.name }) {
            let info = DirectoryNameParser.parse(name)
            let cleaned = ScrapeNaming.cleanBookTitle(name)
            if info.bookCore != cleaned { coreMismatch.append((name, info.bookCore, cleaned)) }
        }
        for name in names {
            let info = DirectoryNameParser.parse(name)
            if !info.isClean { unclean.append(name) }
        }
        let cleanCount = names.count - unclean.count
        let rate = Double(cleanCount) / Double(names.count)
        XCTAssertGreaterThanOrEqual(rate, 0.95, "剥净率不足 95%：unclean=\(unclean)")
        XCTAssertTrue(unclean.isEmpty, "未剥净样本需人工标记：\(unclean)")
        XCTAssertTrue(coreMismatch.isEmpty, "父目录核心不一致：\(coreMismatch)")
        reportCoverage("PARSER names=\(names.count) clean=\(cleanCount) rate=\(String(format: "%.2f", rate * 100))% unclean=\(unclean.count)")
    }

    func testCorpus137StructuralMergeMetrics() async {
        var tree: [String: [MediaItem]] = [:]
        var rootItems: [MediaItem] = []
        var parentDirIds: [String: String] = [:]
        for (bi, book) in FolderCorpus137.books.enumerated() {
            let pid = "p\(bi)"
            parentDirIds[book.name] = pid
            rootItems.append(MediaItem(id: pid, name: book.name, dir: true))
            var parentChildren: [MediaItem] = []
            if !book.directAudioFormat.isEmpty {
                parentChildren.append(MediaItem(id: "\(pid)-direct1", name: "001.\(book.directAudioFormat)", dir: false, size: 100, ext: book.directAudioFormat))
                parentChildren.append(MediaItem(id: "\(pid)-direct2", name: "002.\(book.directAudioFormat)", dir: false, size: 100, ext: book.directAudioFormat))
            }
            for (si, sub) in book.subs.enumerated() {
                let sid = "p\(bi)s\(si)"
                parentChildren.append(MediaItem(id: sid, name: sub.name, dir: true))
                var subChildren: [MediaItem] = []
                if sub.hasNonAudioFile {
                    subChildren.append(MediaItem(id: "\(sid)-txt", name: "说明.txt", dir: false, size: 10, ext: "txt"))
                }
                if !sub.audioFormat.isEmpty {
                    if sub.nestedAudio {
                        let nid = "\(sid)-nested"
                        subChildren.append(MediaItem(id: nid, name: "S01", dir: true))
                        tree[nid] = [
                            MediaItem(id: "\(sid)-a1", name: "001.\(sub.audioFormat)", dir: false, size: 100, ext: sub.audioFormat),
                            MediaItem(id: "\(sid)-a2", name: "002.\(sub.audioFormat)", dir: false, size: 100, ext: sub.audioFormat)
                        ]
                    } else {
                        subChildren.append(MediaItem(id: "\(sid)-a1", name: "001.\(sub.audioFormat)", dir: false, size: 100, ext: sub.audioFormat))
                        subChildren.append(MediaItem(id: "\(sid)-a2", name: "002.\(sub.audioFormat)", dir: false, size: 100, ext: sub.audioFormat))
                    }
                }
                tree[sid] = subChildren
            }
            tree[pid] = parentChildren
        }
        tree[""] = rootItems
        let source = Source(id: "s137", type: .webdav, name: "137")
        let root = LibraryRoot(id: "r137", sourceId: "s137", dirId: "", dirPath: "音书/有声", displayName: "有声")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(root: root, source: source)

        var mergedParents = Set<String>()
        var negativeMerged = Set<String>()
        let parentIds = Set(parentDirIds.values)
        for book in result.books {
            guard let volumes = book.volumeDirs, !volumes.isEmpty else { continue }
            if parentIds.contains(book.dirId) {
                mergedParents.insert(book.dirId)
            }
            if FolderCorpus137.negativeNames.contains(book.folderName) {
                negativeMerged.insert(book.folderName)
            }
        }
        let mergedCount = mergedParents.count
        let falseMerges = negativeMerged.count
        XCTAssertEqual(falseMerges, 0, "误并负样本：\(negativeMerged)")
        XCTAssertEqual(mergedCount, 40, "结构归并父书数量偏离统计基线")
        for name in ["鬼吹灯有声读物", "探龙丨紫襟演播", "封神演义丨凯叔", "斗罗大陆4终极斗罗", "《我的26岁女房客》著：超级大坦克科比 播：头陀渊 1013集完"] {
            if let pid = parentDirIds[name] {
                XCTAssertTrue(mergedParents.contains(pid), "应归并：\(name)")
            }
        }
        for name in FolderCorpus137.negativeNames {
            if let pid = parentDirIds[name] {
                XCTAssertFalse(mergedParents.contains(pid), "不应归并：\(name)")
            }
        }
        XCTAssertTrue(result.books.allSatisfy { $0.volumeDirs == nil || ($0.volumeDirs?.isEmpty == false) })
        XCTAssertGreaterThan(result.books.count, mergedCount)
        // 分类层（root 下 58 个并列书目录）绝不误并
        XCTAssertNil(result.books.first { $0.dirId == "s137" && $0.volumeDirs != nil })
        reportCoverage("MERGE parents=\(FolderCorpus137.books.count) subdirs=\(FolderCorpus137.totalNameCount - FolderCorpus137.books.count) mergedParents=\(mergedCount) falseMerges=\(falseMerges) totalBooks=\(result.books.count)")
    }

    func testMixedAudioFormatsDoNotMerge() async {
        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-book", name: "混格式书", dir: true)],
            "d-book": [
                MediaItem(id: "d-1", name: "1-400", dir: true),
                MediaItem(id: "d-2", name: "401-800", dir: true)
            ],
            "d-1": [MediaItem(id: "a1", name: "001.mp3", dir: false, ext: "mp3")],
            "d-2": [MediaItem(id: "a2", name: "001.wma", dir: false, ext: "wma")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(result.books.count, 2)
        XCTAssertTrue(result.books.allSatisfy { $0.volumeDirs == nil })
    }

    func testStructuralMergeRequiresVolumePartsAndMatchingCore() async {
        let tree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-cat", name: "有声", dir: true)],
            "d-cat": [
                MediaItem(id: "d-a", name: "书A｜1-400", dir: true),
                MediaItem(id: "d-b", name: "书B｜401-800", dir: true)
            ],
            "d-a": [MediaItem(id: "a1", name: "001.mp3", dir: false, ext: "mp3")],
            "d-b": [MediaItem(id: "b1", name: "001.mp3", dir: false, ext: "mp3")]
        ]
        let source = Source(id: "s1", type: .webdav, name: "源")
        let result = await LibraryScanner(listing: FakeListing(tree: tree)).scan(
            root: LibraryRoot(id: "r1", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(result.books.count, 2)
        XCTAssertTrue(result.books.allSatisfy { $0.volumeDirs == nil })

        // 子目录含音频且不能解析为卷部件 → 不归并
        let mixedTree: [String: [MediaItem]] = [
            "": [MediaItem(id: "d-book", name: "某书", dir: true)],
            "d-book": [
                MediaItem(id: "d-1", name: "1-400", dir: true),
                MediaItem(id: "d-extra", name: "附加内容", dir: true)
            ],
            "d-1": [MediaItem(id: "a1", name: "001.mp3", dir: false, ext: "mp3")],
            "d-extra": [MediaItem(id: "b1", name: "特别节目.mp3", dir: false, ext: "mp3")]
        ]
        let mixed = await LibraryScanner(listing: FakeListing(tree: mixedTree)).scan(
            root: LibraryRoot(id: "r2", sourceId: "s1", dirId: "", displayName: "书库"), source: source)
        XCTAssertEqual(mixed.books.count, 2)
        XCTAssertTrue(mixed.books.allSatisfy { $0.volumeDirs == nil })
    }

    func testManualScrapeApplyAndClearFields() {
        let baseBook = Book(sourceId: "s1", dirId: "d1", folderName: "测试书 第2季", title: "", coverSource: .vector)
        let candidate = AudiobookHit(
            source: .ximalaya, title: "我的26岁女房客", author: "作者甲", narrator: "演播乙",
            desc: "简介", category: "都市", coverURL: "https://img/x.jpg", trackCount: 1200, playCount: 99,
            finished: true, score: 9, query: "测试", tags: ["都市", "言情"], albumId: "a1"
        )
        let applied = ManualScrape.apply(candidate: candidate, to: baseBook, now: 1234, lockCover: true)
        XCTAssertEqual(applied.title, "我的26岁女房客")
        XCTAssertEqual(applied.author, "作者甲")
        XCTAssertEqual(applied.narrator, "演播乙")
        XCTAssertEqual(applied.desc, "简介")
        XCTAssertEqual(applied.category, "都市")
        XCTAssertEqual(applied.tags, ["都市", "言情"])
        XCTAssertEqual(applied.isFinished, true)
        XCTAssertEqual(applied.metaSource, "ximalaya")
        XCTAssertEqual(applied.coverURL, "https://img/x.jpg")
        XCTAssertEqual(applied.coverSource, .ximalaya)
        XCTAssertEqual(applied.coverLocked, true)
        XCTAssertEqual(applied.scrapedAt, 1234)

        let cleared = ManualScrape.cleared(applied, now: 2345)
        XCTAssertEqual(cleared.title, "测试书")
        XCTAssertEqual(cleared.author, "")
        XCTAssertEqual(cleared.narrator, "")
        XCTAssertEqual(cleared.desc, "")
        XCTAssertNil(cleared.category)
        XCTAssertNil(cleared.metaSource)
        XCTAssertNil(cleared.tags)
        XCTAssertNil(cleared.isFinished)
        XCTAssertEqual(cleared.coverURL, "")
        XCTAssertEqual(cleared.coverSource, .vector)
        XCTAssertEqual(cleared.coverLocked, false)
        XCTAssertEqual(cleared.scrapedAt, 0)
    }

    func testManualCandidateRankingKeepsArbitraryKeywordAndDedupes() {
        let hits = [
            AudiobookHit(source: .qingting, title: "无关书名", author: "甲", trackCount: 10),
            AudiobookHit(source: .ximalaya, title: "诡秘之主", author: "爱潜水的乌贼", narrator: "紫襟", coverURL: "https://x/c.jpg", trackCount: 2059, playCount: 1000000),
            AudiobookHit(source: .ximalaya, title: "诡秘之主", author: "爱潜水的乌贼", narrator: "紫襟", coverURL: "https://x/c.jpg", trackCount: 2059, playCount: 1000000),
            AudiobookHit(source: .missevan, title: "诡秘之主 广播剧", trackCount: 100),
            AudiobookHit(source: .weread, title: "诡秘之主 点评", trackCount: 1)
        ]
        let ranked = AudiobookScraper.rankCandidates(hits, query: "诡秘之主")
        XCTAssertEqual(ranked.count, 3)
        XCTAssertEqual(ranked.first?.title, "诡秘之主")
        XCTAssertEqual(ranked.first?.source, .ximalaya)
        XCTAssertTrue(ranked.contains { $0.title == "无关书名" })
        // 任意关键词不强制标题匹配：仍返回候选而不是空
        let other = AudiobookScraper.rankCandidates(hits, query: "完全不同的关键词")
        XCTAssertEqual(other.count, 3)
        XCTAssertFalse(other.contains { $0.title == "诡秘之主 点评" })
    }

    func testManualFolderMergeOrderUndoAndCodable() throws {
        let selA = FolderMergeSelection(dirId: "d1", dirPath: "音书/有声/书/1-400", name: "1-400", trackCount: 2)
        let selB = FolderMergeSelection(dirId: "d2", dirPath: "音书/有声/书/401-800", name: "401-800", trackCount: 3)
        let v1 = BookVolume(dirId: selA.dirId, dirPath: selA.dirPath, name: selA.name, trackCount: selA.trackCount)
        let v2 = BookVolume(dirId: selB.dirId, dirPath: selB.dirPath, name: selB.name, trackCount: selB.trackCount)
        XCTAssertNotEqual(
            ManualFolderMerge.mergedDirId(sourceId: "s1", volumeDirIds: ["d1", "d2"]),
            ManualFolderMerge.mergedDirId(sourceId: "s1", volumeDirIds: ["d1"])
        )
        XCTAssertEqual(
            ManualFolderMerge.mergedDirId(sourceId: "s1", volumeDirIds: ["d1", "d2"]),
            ManualFolderMerge.mergedDirId(sourceId: "s1", volumeDirIds: ["d1", "d2"])
        )
        let merged = ManualFolderMerge.makeMergedBook(
            sourceId: "s1", parentPath: "音书/有声/书", title: "我的26岁女房客",
            volumes: [v2, v1], coverItemId: nil, totalSize: 500, now: 1000
        )
        XCTAssertEqual(merged.volumeDirs?.map { $0.dirId }, ["d2", "d1"])
        XCTAssertEqual(merged.trackCount, 5)
        XCTAssertEqual(merged.totalSize, 500)
        XCTAssertEqual(merged.title, "我的26岁女房客")
        XCTAssertEqual(merged.rootId, ManualFolderMerge.rootId)
        let record = ManualBookMerge(
            id: merged.id, sourceId: "s1", mergedBookId: merged.id,
            volumeDirIds: ["d2", "d1"], previousBooks: [], createdAt: 1000
        )
        let round = try JSONDecoder().decode(ManualBookMerge.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(round, record)
        let individuals = ManualFolderMerge.individualBooks(record: record, mergedBook: merged, now: 2000)
        XCTAssertEqual(individuals.map { $0.dirId }, ["d2", "d1"])
        XCTAssertEqual(Set(individuals.map { $0.id }).count, 2)
        XCTAssertEqual(individuals.first?.trackCount, 3)
        XCTAssertEqual(individuals.first?.title, "书")
    }

    /// 探活候选：只取非目录、size>0 的音频，按体积升序取前 N（避免大文件 `download file size limit` 误判 Cookie 失效）。
    func testProbeCandidatesPickSmallestAudioFiles() {
        let items = [
            MediaItem(id: "d1", name: "子目录", dir: true, size: 1, ext: ""),
            MediaItem(id: "f1", name: "大文件.wma", dir: false, size: 9_000_000, ext: "wma"),
            MediaItem(id: "f2", name: "封面.jpg", dir: false, size: 100, ext: "jpg"),
            MediaItem(id: "f3", name: "说明.txt", dir: false, size: 10, ext: "txt"),
            MediaItem(id: "f4", name: "零字节.mp3", dir: false, size: 0, ext: "mp3"),
            MediaItem(id: "f5", name: "小文件.flv", dir: false, size: 1_000, ext: "flv"),
            MediaItem(id: "f6", name: "中文件.m4a", dir: false, size: 50_000, ext: "m4a"),
            MediaItem(id: "f7", name: "无ext字段.mp3", dir: false, size: 20_000, ext: "")
        ]
        let picked = QuarkClient.probeCandidates(from: items, limit: 3)
        XCTAssertEqual(picked.map { $0.id }, ["f5", "f7", "f6"])
        XCTAssertEqual(QuarkClient.probeCandidates(from: items, limit: 2).map { $0.id }, ["f5", "f7"])
        XCTAssertTrue(QuarkClient.probeCandidates(from: [], limit: 3).isEmpty)
        let noAudio = [items[0], items[2], items[3]]
        XCTAssertTrue(QuarkClient.probeCandidates(from: noAudio).isEmpty)
    }

    func testFolderMergePathsCommonParent() {
        let same = FolderMergePaths.commonParent(of: ["音书/有声/书/1-400", "音书/有声/书/401-800"])
        XCTAssertEqual(same.path, "音书/有声/书")
        XCTAssertEqual(same.name, "书")
        let top = FolderMergePaths.commonParent(of: ["音书/有声/第一季", "音书/有声/第二季"])
        XCTAssertEqual(top.path, "音书/有声")
        XCTAssertEqual(top.name, "有声")
        let none = FolderMergePaths.commonParent(of: ["第一季", "第二季"])
        XCTAssertEqual(none.path, "")
        XCTAssertEqual(none.name, "")
        XCTAssertEqual(FolderMergePaths.parentPath(of: "a/b/c"), "a/b")
        XCTAssertEqual(FolderMergePaths.parentPath(of: "a"), "")
    }


    // MARK: - 文件目录空白修复：列表重试/排序/递归兜底/目录树摘要

    func testQuarkListQueryRetryParamsAndFilenameSort() {
        let first = Dictionary(uniqueKeysWithValues: QuarkClient.listQuery(fid: "d1", page: 1, size: 200))
        XCTAssertEqual(first["pdir_fid"], "d1")
        XCTAssertEqual(first["_fetch_sub_dirs"], "0")
        XCTAssertEqual(first["_sort"], "file_type:asc,file_name:asc")
        XCTAssertNil(first["fetch_all_file"])

        let retry = Dictionary(uniqueKeysWithValues: QuarkClient.listQuery(fid: "d1", page: 2, size: 50, retry: true))
        XCTAssertEqual(retry["pdir_fid"], "d1")
        XCTAssertEqual(retry["_page"], "2")
        XCTAssertEqual(retry["_size"], "50")
        XCTAssertEqual(retry["_fetch_sub_dirs"], "1")
        XCTAssertEqual(retry["fetch_all_file"], "1")
        XCTAssertEqual(retry["_sort"], "file_type:asc,file_name:asc")
    }

    func testMergeEmptyRetryUsesRetryOnlyWhenFirstEmpty() {
        let a = MediaItem(id: "a", name: "a.mp3", dir: false, ext: "mp3")
        let b = MediaItem(id: "b", name: "b.mp3", dir: false, ext: "mp3")

        let firstEmpty = QuarkClient.mergeEmptyRetry(initial: ([], 0), retry: ([b], 7))
        XCTAssertEqual(firstEmpty.items.map { $0.id }, ["b"])
        XCTAssertEqual(firstEmpty.total, 7)

        let firstNonEmpty = QuarkClient.mergeEmptyRetry(initial: ([a], 1), retry: ([b], 7))
        XCTAssertEqual(firstNonEmpty.items.map { $0.id }, ["a"])
        XCTAssertEqual(firstNonEmpty.total, 1)

        let bothEmptyKeepsInitialTotal = QuarkClient.mergeEmptyRetry(initial: ([], 3), retry: ([], 0))
        XCTAssertTrue(bothEmptyKeepsInitialTotal.items.isEmpty)
        XCTAssertEqual(bothEmptyKeepsInitialTotal.total, 3)

        let retryTotalFallback = QuarkClient.mergeEmptyRetry(initial: ([], 0), retry: ([], 9))
        XCTAssertEqual(retryTotalFallback.total, 9)
    }

    func testParseListFilenameAliasesAndTopLevelMetadata() {
        let json = """
        {"status":200,"code":0,"metadata":{"_total":5},"data":{"list":[
          {"filename":"甲.mp3","fid":"f1","file_type":1,"size":10},
          {"name":"子目录","fid":"d1","file_type":0},
          {"file_name":"乙.flac","fid":"f2","file_type":1,"size":20}
        ]}}
        """
        let parsed = QuarkParsing.parseList(Data(json.utf8))
        XCTAssertEqual(parsed?.items.map { $0.name }, ["甲.mp3", "子目录", "乙.flac"])
        XCTAssertEqual(parsed?.items.map { $0.dir }, [false, true, false])
        XCTAssertEqual(parsed?.total, 5)

        let nested = """
        {"status":200,"metadata":{"_total":5},"data":{"metadata":{"_total":8},"list":[]}}
        """
        XCTAssertEqual(QuarkParsing.parseList(Data(nested.utf8))?.total, 8)
    }

    func testMediaResolverCollectSubdirAudioDepthJunkAndSort() async throws {
        let root = [
            MediaItem(id: "d2", name: "第二季", dir: true),
            MediaItem(id: "d1", name: "第一季", dir: true),
            MediaItem(id: "junk", name: "$RECYCLE.BIN", dir: true),
            MediaItem(id: "aux", name: "封面", dir: true),
            MediaItem(id: "root", name: "根目录.mp3", dir: false, ext: "mp3")
        ]
        let responses: [String: [MediaItem]] = [
            "d1": [
                MediaItem(id: "a10", name: "第10集.mp3", dir: false, ext: "mp3"),
                MediaItem(id: "b1dir", name: "花絮", dir: true)
            ],
            "b1dir": [
                MediaItem(id: "b1", name: "花絮1.m4a", dir: false, ext: "m4a"),
                MediaItem(id: "deepdir", name: "更深", dir: true)
            ],
            "deepdir": [MediaItem(id: "deep", name: "不应读取.mp3", dir: false, ext: "mp3")],
            "d2": [
                MediaItem(id: "c2", name: "第2集.mp3", dir: false, ext: "mp3")
            ],
            "junk": [MediaItem(id: "j", name: "垃圾.mp3", dir: false, ext: "mp3")],
            "aux": [MediaItem(id: "x", name: "封面文字.mp3", dir: false, ext: "mp3")]
        ]
        let audio = try await MediaResolver.collectSubdirAudio(from: root, maxDepth: 2) { id in
            responses[id] ?? []
        }
        XCTAssertEqual(Set(audio.map { $0.id }), Set(["a10", "b1", "c2"]))
        XCTAssertEqual(audio, MediaSorter.audioList(audio))
        XCTAssertTrue(audio.allSatisfy { !$0.dir })

        let none = try await MediaResolver.collectSubdirAudio(from: root, maxDepth: 0) { _ in
            responses["d1"] ?? []
        }
        XCTAssertTrue(none.isEmpty)
    }

    func testPlaylistSortModesNaturalAndStable() {
        let items = [
            MediaItem(id: "e10", name: "第10集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "bonusA", name: "番外.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "e2", name: "第2集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "e1", name: "第1集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "bonusB", name: "番外.mp3", dir: false, ext: "mp3")
        ]
        XCTAssertEqual(MediaSorter.sortPlaylist(items, mode: .original).map { $0.id }, ["e10", "bonusA", "e2", "e1", "bonusB"])
        XCTAssertEqual(MediaSorter.sortPlaylist(items, mode: .nameAsc).map { $0.id }, ["e1", "e2", "e10", "bonusA", "bonusB"])
        XCTAssertEqual(MediaSorter.sortPlaylist(items, mode: .nameDesc).map { $0.id }, ["bonusA", "bonusB", "e10", "e2", "e1"])
        XCTAssertEqual(MediaSorter.sortPlaylist(items, mode: .nameAsc).count, items.count)
    }

    func testPlaylistReorderLocatesCurrentItem() {
        let original = [
            MediaItem(id: "c", name: "第3集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "a", name: "第1集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "b", name: "第2集.mp3", dir: false, ext: "mp3")
        ]
        let current = original[0]
        let asc = MediaSorter.sortPlaylist(original, mode: .nameAsc)
        let currentIdx = MediaSorter.indexOfCurrent(asc, current: current)
        XCTAssertEqual(currentIdx, 2)
        XCTAssertEqual(asc[currentIdx ?? 0].id, current.id)
        let back = MediaSorter.sortPlaylist(original, mode: .original)
        XCTAssertEqual(MediaSorter.indexOfCurrent(back, current: current), 0)
        XCTAssertNil(MediaSorter.indexOfCurrent(asc, current: MediaItem(id: "zz", name: "不存在.mp3", dir: false, ext: "mp3")))
    }

    func testManualMergeRecordStoresParentAndOriginalRootAndRestoresOnSplit() throws {
        // 旧 JSON（无 parentDirId / originalRootId 字段）仍可解码
        let legacyJSON = """
        {"id":"s1|merge-x","sourceId":"s1","mergedBookId":"s1|merge-x","volumeDirIds":["d1","d2"],"previousBooks":[],"createdAt":1000}
        """
        let legacy = try JSONDecoder().decode(ManualBookMerge.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.parentDirId)
        XCTAssertNil(legacy.originalRootId)
        XCTAssertTrue(ManualFolderMerge.hiddenParentIds(record: legacy).isEmpty)

        let v1 = BookVolume(dirId: "d1", dirPath: "音书/有声/书/第1季", name: "第1季", trackCount: 2)
        let v2 = BookVolume(dirId: "d2", dirPath: "音书/有声/书/第2季", name: "第2季", trackCount: 3)
        let merged = ManualFolderMerge.makeMergedBook(
            sourceId: "s1", parentPath: "音书/有声/书", title: "书",
            volumes: [v1, v2], coverItemId: nil, totalSize: 300, now: 1000
        )
        let record = ManualBookMerge(
            id: merged.id, sourceId: "s1", mergedBookId: merged.id,
            volumeDirIds: ["d1", "d2"], previousBooks: [], createdAt: 1000,
            parentDirId: "d-parent", originalRootId: "lr-abc"
        )
        XCTAssertEqual(ManualFolderMerge.hiddenParentIds(record: record), ["d-parent"])
        let round = try JSONDecoder().decode(ManualBookMerge.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(round, record)
        let restored = ManualFolderMerge.individualBooks(record: record, mergedBook: merged, now: 2000)
        XCTAssertEqual(restored.map { $0.rootId }, ["lr-abc", "lr-abc"])
        XCTAssertFalse(restored.contains { $0.rootId == ManualFolderMerge.rootId })
        // 旧记录无 originalRootId：不把占位 manual-merge 写回 rootId
        let legacyMerged = ManualFolderMerge.makeMergedBook(
            sourceId: "s1", parentPath: "音书/有声/书", title: "书",
            volumes: [v1], coverItemId: nil, totalSize: 100, now: 1000
        )
        let restoredLegacy = ManualFolderMerge.individualBooks(record: legacy, mergedBook: legacyMerged, now: 2000)
        XCTAssertEqual(restoredLegacy.map { $0.rootId }, [""])
    }

    func testFolderMergeSamePathIgnoresEdgeSlashes() {
        XCTAssertTrue(FolderMergePaths.samePath("音书/有声/剑来", "/音书/有声/剑来/"))
        XCTAssertFalse(FolderMergePaths.samePath("音书/有声/剑来", "音书/有声/剑来1-7季"))
    }

    // MARK: - 新 8 项：路径分段 / 续听恢复 / 书架多选 / 发布节流

    func testBrowsePathSegmentsAndTruncation() {
        let stack = [
            BrowseCrumb(id: "", path: "", name: "夸克"),
            BrowseCrumb(id: "d1", path: "音书", name: "音书"),
            BrowseCrumb(id: "d2", path: "音书/某书", name: "某书")
        ]
        XCTAssertEqual(BrowsePath.segments(rootName: "夸克", stack: []),
                       [BrowseCrumb(id: "", path: "", name: "夸克")])
        XCTAssertEqual(BrowsePath.segments(rootName: "夸克", stack: []).first?.id, "")
        let segs = BrowsePath.segments(rootName: "夸克", stack: stack)
        XCTAssertEqual(segs.map { $0.name }, ["夸克", "音书", "某书"])
        XCTAssertEqual(BrowsePath.truncated(stack, to: 1).map { $0.id }, ["", "d1"])
        XCTAssertEqual(BrowsePath.truncated(stack, to: 0).map { $0.name }, ["夸克"])
        XCTAssertEqual(BrowsePath.truncated(stack, to: 99).map { $0.id }, ["", "d1", "d2"])
        XCTAssertEqual(BrowsePath.truncated(stack, to: -5).map { $0.id }, [""])
        XCTAssertTrue(BrowsePath.truncated([], to: 2).isEmpty)
        XCTAssertFalse(BrowsePath.canJump(stack, to: 2))
        XCTAssertTrue(BrowsePath.canJump(stack, to: 1))
        XCTAssertTrue(BrowsePath.canJump(stack, to: 0))
        XCTAssertFalse(BrowsePath.canJump(stack, to: -1))
        XCTAssertFalse(BrowsePath.canJump([], to: 0))
    }

    func testBrowsePathInitialStackRootlessAndNormalLayers() {
        // 详情页进入非根目录（rootless）：只建 seed 单层，goBack 时 stack.count == 1 → dismiss 回详情
        let rootless = BrowsePath.initialStack(
            rootName: "夸克", sourceId: "s1", dirId: "d1",
            dirPath: "音书/某书", folder: "某书", rootless: true
        )
        XCTAssertEqual(rootless, [BrowseCrumb(id: "d1", path: "音书/某书", name: "某书")])
        // 普通入口非根目录：仍为 [来源根, seed] 两层
        let normal = BrowsePath.initialStack(
            rootName: "夸克", sourceId: "s1", dirId: "d1",
            dirPath: "音书/某书", folder: "某书", rootless: false
        )
        XCTAssertEqual(normal.map { $0.id }, ["", "d1"])
        XCTAssertEqual(normal.map { $0.name }, ["夸克", "某书"])
        // seed 为空 / 等于来源根（根目录 metaId）→ 回落根段，rootless 也只有一层根
        for rootId in ["", "s1", "0", "/"] {
            let r = BrowsePath.initialStack(
                rootName: "夸克", sourceId: "s1", dirId: rootId,
                dirPath: "音书", folder: "某书", rootless: true
            )
            XCTAssertEqual(r, [BrowseCrumb(id: "", path: "", name: "夸克")])
            let n = BrowsePath.initialStack(
                rootName: "夸克", sourceId: "s1", dirId: rootId,
                dirPath: "音书", folder: "某书", rootless: false
            )
            XCTAssertEqual(n, [BrowseCrumb(id: "", path: "", name: "夸克")])
        }
        // 普通入口 folder 为空时 seed 名回落来源名
        let noFolder = BrowsePath.initialStack(
            rootName: "夸克", sourceId: "s1", dirId: "d1",
            dirPath: "", folder: "", rootless: true
        )
        XCTAssertEqual(noFolder.map { $0.name }, ["夸克"])
    }

    func testBottomChromeExtra() {
        // 迷你条可见（chrome > 0）且页面系统安全区不足 → 补足 chrome 高度
        XCTAssertEqual(bottomChromeExtra(chrome: 107, safeBottom: 34), 107)
        XCTAssertEqual(bottomChromeExtra(chrome: 73, safeBottom: 0), 73)
        // 系统已把 inset 传进 destination（safeBottom >= chrome）→ 不重复叠加
        XCTAssertEqual(bottomChromeExtra(chrome: 73, safeBottom: 73), 0)
        XCTAssertEqual(bottomChromeExtra(chrome: 73, safeBottom: 107), 0)
        // chrome 为 0（迷你条隐藏 / 播放器在顶）→ 恒为 0
        XCTAssertEqual(bottomChromeExtra(chrome: 0, safeBottom: 0), 0)
        XCTAssertEqual(bottomChromeExtra(chrome: 0, safeBottom: 34), 0)
    }

    func testQueueRestorePlanFromSnapshotAndProgress() {
        let items = [
            MediaItem(id: "a", name: "第1集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "b", name: "第2集.mp3", dir: false, ext: "mp3"),
            MediaItem(id: "c", name: "第3集.mp3", dir: false, ext: "mp3")
        ]
        let snapshot = QueueSnapshot(srcId: "s1", folder: "某书", idx: 1, dirId: "d1", dirPath: "音书/某书", items: items)
        let pos: [String: ProgressEntry] = [
            "s1|b": ProgressEntry(t: 120, d: 600, at: 1000, finished: false)
        ]
        let plan = QueueRestore.plan(snapshot: snapshot, pos: pos)
        XCTAssertEqual(plan?.index, 1)
        XCTAssertEqual(plan?.item.id, "b")
        XCTAssertEqual(plan?.pos, 120)
        XCTAssertEqual(plan?.dur, 600)
        XCTAssertEqual(plan?.items.count, 3)
        XCTAssertEqual(plan?.folder, "某书")
        XCTAssertEqual(plan?.dirId, "d1")
        XCTAssertEqual(plan?.dirPath, "音书/某书")

        // 无进度：pos/dur 为 0
        let noProg = QueueRestore.plan(snapshot: snapshot, pos: [:])
        XCTAssertEqual(noProg?.pos, 0)
        XCTAssertEqual(noProg?.dur, 0)
        // 越界 / 空 items / nil 快照
        var bad = snapshot; bad.idx = 3
        XCTAssertNil(QueueRestore.plan(snapshot: bad, pos: pos))
        var badIdx = snapshot; badIdx.idx = -1
        XCTAssertNil(QueueRestore.plan(snapshot: badIdx, pos: pos))
        let empty = QueueSnapshot(srcId: "s1", folder: "f", idx: 0, dirId: "", dirPath: "", items: [])
        XCTAssertNil(QueueRestore.plan(snapshot: empty, pos: pos))
        XCTAssertNil(QueueRestore.plan(snapshot: nil, pos: pos))
        // 负进度夹到 0
        let neg = QueueRestore.plan(snapshot: snapshot, pos: ["s1|b": ProgressEntry(t: -5, d: -1, at: 1, finished: nil)])
        XCTAssertEqual(neg?.pos, 0)
        XCTAssertEqual(neg?.dur, 0)
    }

    func testShelfSelectionStateAndMergePlan() {
        var state = ShelfSelectionState()
        XCTAssertFalse(state.isSelecting)
        XCTAssertFalse(state.canScrape)
        state.enter()
        XCTAssertTrue(state.isSelecting)
        state.toggle(bookId: "b1")
        XCTAssertEqual(state.count, 1)
        XCTAssertTrue(state.canScrape)
        XCTAssertTrue(state.canRemove)
        XCTAssertFalse(state.canMerge)
        state.toggle(bookId: "b2")
        XCTAssertTrue(state.canMerge)
        state.toggle(bookId: "b1")
        XCTAssertFalse(state.isSelected("b1"))
        XCTAssertTrue(state.isSelected("b2"))
        state.exit()
        XCTAssertFalse(state.isSelecting)
        XCTAssertEqual(state.count, 0)

        let b1 = Book(sourceId: "s1", dirId: "d1", dirPath: "音书/有声/甲", folderName: "甲")
        let b2 = Book(sourceId: "s1", dirId: "d2", dirPath: "音书/有声/乙", folderName: "乙")
        let other = Book(sourceId: "s2", dirId: "d3", dirPath: "音书/有声/丙", folderName: "丙")
        let merged = Book(sourceId: "s1", dirId: "merge-abc", dirPath: "音书/有声", folderName: "合并")
        let sel = stateWith(["s1|d2", "s1|d1"])
        XCTAssertEqual(sel.selectedBooks(in: [b1, b2]).map { $0.id }, [b1.id, b2.id])

        let plan = ShelfMergePlan.build(books: [b1, b2], selectedIds: [b1.id, b2.id])
        XCTAssertEqual(plan?.sourceId, "s1")
        XCTAssertEqual(plan?.parentPath, "音书/有声")
        XCTAssertEqual(plan?.parentName, "有声")
        XCTAssertEqual(plan?.selections.map { $0.dirId }, ["d1", "d2"])
        XCTAssertNil(ShelfMergePlan.build(books: [b1, b2], selectedIds: [b1.id]))
        XCTAssertNil(ShelfMergePlan.build(books: [b1, other], selectedIds: [b1.id, other.id]))
        XCTAssertNil(ShelfMergePlan.build(books: [b1, merged], selectedIds: [b1.id, merged.id]))
        let noDir = Book(sourceId: "s1", dirId: "", dirPath: "", folderName: "空")
        XCTAssertNil(ShelfMergePlan.build(books: [b1, noDir], selectedIds: [b1.id, noDir.id]))
    }

    func testPublishThrottle() {
        var throttle = PublishThrottle(interval: 0.5)
        XCTAssertTrue(throttle.shouldPublish(now: 100.0))
        XCTAssertFalse(throttle.shouldPublish(now: 100.2))
        XCTAssertFalse(throttle.shouldPublish(now: 100.49))
        XCTAssertTrue(throttle.shouldPublish(now: 100.5))
        XCTAssertFalse(throttle.shouldPublish(now: 100.9))
        XCTAssertTrue(throttle.shouldPublish(now: 101.0))
        throttle.reset()
        XCTAssertTrue(throttle.shouldPublish(now: 101.01))
    }

    private func stateWith(_ ids: [String]) -> ShelfSelectionState {
        var s = ShelfSelectionState()
        s.enter()
        for id in ids { s.toggle(bookId: id) }
        return s
    }
}
