import Foundation

/// 磁盘缓存管理：
/// - 音频缓存文件 `audio/<md5(title|sub)[:16 位 hex]>.dat`（与直链 URL 无关），旁挂 `.size`；
/// - 封面缓存 `covers/<md5(url)[:16]>.img`；
/// - 音频 24 个 / 封面 200 张 LRU 上限（按 mtime 淘汰最旧；书库滚动不反复重下）；
/// - 版本变更时清空缓存（对应 MainActivity 升级清 WebView 缓存）。
final class AudioCacheManager {
    let root: URL
    let audioDir: URL
    let coverDir: URL
    let maxAudioFiles = 24
    let maxCoverFiles = 200
    static let versionDefaultsKey = "ts_ios_cache_version"

    init(root: URL) {
        self.root = root
        self.audioDir = root.appendingPathComponent("audio", isDirectory: true)
        self.coverDir = root.appendingPathComponent("covers", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: audioDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: coverDir, withIntermediateDirectories: true)
    }

    static func defaultRoot() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("TingShu", isDirectory: true)
    }

    /// 缓存键：md5("title|sub") 前 8 字节 hex（16 字符），与 Android `PlayerService.cacheKey` 一致。
    static func cacheKey(title: String, sub: String) -> String {
        String(MD5.hex("\(title)|\(sub)").prefix(16))
    }

    func audioFile(key: String) -> URL {
        audioDir.appendingPathComponent(key + ".dat")
    }

    func sizeFile(key: String) -> URL {
        audioDir.appendingPathComponent(key + ".size")
    }

    func coverFile(coverURL: String) -> URL {
        coverDir.appendingPathComponent(String(MD5.hex(coverURL).prefix(16)) + ".img")
    }

    func savedSize(key: String) -> Int64 {
        guard let text = try? String(contentsOf: sizeFile(key: key), encoding: .utf8) else { return 0 }
        return Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    func storeSize(_ size: Int64, key: String) {
        try? "\(size)".data(using: .utf8)?.write(to: sizeFile(key: key), options: [.atomic])
    }

    func remuxFile(key: String, ext: String) -> URL {
        audioDir.appendingPathComponent("\(key).remux.\(ext.lowercased())")
    }

    /// 阶段 A：删除某个 key 的音频缓存与 `.size`（坏缓存清理 / 重解析前）；
    /// 阶段 E：一并清理 FLV 解包伴随文件（`.remux.aac` / `.remux.mp3`）。
    func removeAudioCache(key: String) {
        let fm = FileManager.default
        try? fm.removeItem(at: audioFile(key: key))
        try? fm.removeItem(at: sizeFile(key: key))
        try? fm.removeItem(at: remuxFile(key: key, ext: "aac"))
        try? fm.removeItem(at: remuxFile(key: key, ext: "mp3"))
    }

    /// 冷启动自检单个缓存：< 1KB 或魔数不符（如被当成音频缓存的 JSON/HTML 错误体）→ 删除。
    @discardableResult
    func sanitizeAudioCache(key: String) -> Bool {
        let file = audioFile(key: key)
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        let size = cachedAudioSize(key: key)
        let bad: Bool
        if size <= 0 {
            bad = true
        } else if size < 1024 {
            bad = true
        } else {
            bad = !AudioMagic.fileLooksLikeAudio(file)
        }
        if bad {
            removeAudioCache(key: key)
        }
        return bad
    }

    /// 启动时扫描全部 `.dat`，清掉坏缓存（解决「一次失败永久失败」）。
    @discardableResult
    func sanitizeCorruptAudio() -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: audioDir.path) else { return 0 }
        var removed = 0
        for name in names where name.hasSuffix(".dat") {
            let key = (name as NSString).deletingPathExtension
            if sanitizeAudioCache(key: key) { removed += 1 }
        }
        return removed
    }

    func cachedAudioSize(key: String) -> Int64 {
        let path = audioFile(key: key).path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    /// 只保留最近 24 个 `.dat`（按 mtime），清理对应 `.size` 与孤儿 `.size`。
    @discardableResult
    func pruneAudio() -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: audioDir.path) else { return 0 }
        var datFiles: [(url: URL, mtime: Date)] = []
        for name in names where name.hasSuffix(".dat") {
            let u = audioDir.appendingPathComponent(name)
            let mtime = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            datFiles.append((u, mtime))
        }
        datFiles.sort { $0.mtime < $1.mtime }
        var removed = 0
        if datFiles.count > maxAudioFiles {
            for entry in datFiles.prefix(datFiles.count - maxAudioFiles) {
                try? fm.removeItem(at: entry.url)
                let sizeURL = entry.url.deletingPathExtension().appendingPathExtension("size")
                try? fm.removeItem(at: sizeURL)
                removed += 1
            }
        }
        // 孤儿 .size 与孤儿 FLV 解包伴随文件（.remux.aac / .remux.mp3）
        let liveKeys = Set(datFiles.suffix(maxAudioFiles).map { $0.url.deletingPathExtension().lastPathComponent })
        for name in names where name.hasSuffix(".size") {
            let key = (name as NSString).deletingPathExtension
            if !liveKeys.contains(key) {
                try? fm.removeItem(at: audioDir.appendingPathComponent(name))
            }
        }
        for name in names where name.hasSuffix(".remux.aac") || name.hasSuffix(".remux.mp3") {
            let key: String
            if name.hasSuffix(".remux.aac") {
                key = String(name.dropLast(".remux.aac".count))
            } else {
                key = String(name.dropLast(".remux.mp3".count))
            }
            if !liveKeys.contains(key) {
                try? fm.removeItem(at: audioDir.appendingPathComponent(name))
            }
        }
        return removed
    }

    /// 封面缓存只保留最近 200 张。
    @discardableResult
    func pruneCovers() -> Int {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: coverDir.path) else { return 0 }
        var files: [(url: URL, mtime: Date)] = []
        for name in names where name.hasSuffix(".img") {
            let u = coverDir.appendingPathComponent(name)
            let mtime = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast
            files.append((u, mtime))
        }
        files.sort { $0.mtime < $1.mtime }
        var removed = 0
        if files.count > maxCoverFiles {
            for entry in files.prefix(files.count - maxCoverFiles) {
                try? fm.removeItem(at: entry.url)
                removed += 1
            }
        }
        return removed
    }

    func totalBytes() -> (audio: Int64, covers: Int64) {
        func sizeOfDir(_ dir: URL) -> Int64 {
            let fm = FileManager.default
            guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return 0 }
            var total: Int64 = 0
            for name in names {
                let p = dir.appendingPathComponent(name).path
                if let attrs = try? fm.attributesOfItem(atPath: p), let n = attrs[.size] as? NSNumber {
                    total += n.int64Value
                }
            }
            return total
        }
        return (sizeOfDir(audioDir), sizeOfDir(coverDir))
    }

    func clearAll() {
        let fm = FileManager.default
        if let names = try? fm.contentsOfDirectory(atPath: audioDir.path) {
            for name in names { try? fm.removeItem(at: audioDir.appendingPathComponent(name)) }
        }
        if let names = try? fm.contentsOfDirectory(atPath: coverDir.path) {
            for name in names { try? fm.removeItem(at: coverDir.appendingPathComponent(name)) }
        }
    }

    /// 版本变化（升级/首装后版本不同）→ 清缓存再写新版本号。
    func resetIfVersionChanged() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: Self.versionDefaultsKey)
        if let saved, saved != AppInfo.versionKey {
            clearAll()
        }
        defaults.set(AppInfo.versionKey, forKey: Self.versionDefaultsKey)
    }
}
