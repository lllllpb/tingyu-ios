import SwiftUI
import UIKit
import ImageIO

/// 封面加载器：内存缓存 + 磁盘缓存（`Caches/TingShu/covers/<md5(url)[:16]>.img`，200 张 LRU）
/// + 640px 降采样。网络失败/离线时返回 nil，视图自动回退矢量书封。
@MainActor
final class CoverLoader: ObservableObject {
    @Published private(set) var images: [String: UIImage] = [:]

    private let cache: AudioCacheManager
    private let log: DiagnosticLog?
    private let maxPixel: CGFloat = 640
    private var diskMemCache: [String: UIImage] = [:]
    private var loadedMissing: Set<String> = []
    private var loading: Set<String> = []

    init(cache: AudioCacheManager, log: DiagnosticLog? = nil) {
        self.cache = cache
        self.log = log
    }

    /// 读图（不会触发网络；不修改 @Published，避免在 body 里发布变更）。
    func image(for coverURL: String) -> UIImage? {
        if coverURL.isEmpty { return nil }
        if let image = images[coverURL] { return image }
        if let image = diskMemCache[coverURL] { return image }
        if loadedMissing.contains(coverURL) { return nil }
        let file = cache.coverFile(coverURL: coverURL)
        guard let data = try? Data(contentsOf: file), let image = UIImage(data: data) else {
            loadedMissing.insert(coverURL)
            return nil
        }
        diskMemCache[coverURL] = image
        return image
    }

    /// 本地来源书签（file:// 封面需要 security-scoped 读取）；由 AppEnvironment 注入。
    var bookmarkProvider: (@MainActor () -> [String])?

    /// 异步下载（可选自定义请求头，如夸克直链的 Cookie/Referer；本地文件可显式传 bookmark）。
    func load(coverURL: String, headers: [String: String] = [:], bookmark: String? = nil) {
        guard !coverURL.isEmpty else { return }
        if images[coverURL] != nil || loading.contains(coverURL) { return }
        if image(for: coverURL) != nil { return }
        loading.insert(coverURL)
        var bookmarks: [String] = []
        if let bookmark, !bookmark.isEmpty { bookmarks.append(bookmark) }
        if URL(string: coverURL)?.isFileURL == true, let provider = bookmarkProvider {
            for item in provider() where !bookmarks.contains(item) { bookmarks.append(item) }
        }
        let cache = self.cache
        let maxPixel = self.maxPixel
        Task { [weak self] in
            // 读盘/网络/降采样/写盘全部在非主线程执行，避免书架滚动掉帧
            let loaded = await Self.fetchAndStore(
                coverURL: coverURL,
                headers: headers,
                bookmarks: bookmarks,
                cache: cache,
                maxPixel: maxPixel
            )
            guard let self else { return }
            self.loading.remove(coverURL)
            if let loaded {
                self.loadedMissing.remove(coverURL)
                self.images[coverURL] = loaded
            } else {
                self.loadedMissing.insert(coverURL)
            }
        }
    }

    private nonisolated static func fetchAndStore(
        coverURL: String,
        headers: [String: String],
        bookmarks: [String],
        cache: AudioCacheManager,
        maxPixel: CGFloat
    ) async -> UIImage? {
        guard let url = URL(string: coverURL) else { return nil }
        var data: Data?
        if url.isFileURL {
            data = readLocalFile(url: url, bookmarks: bookmarks)
        } else {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue(TingShuHTTP.userAgent, forHTTPHeaderField: "User-Agent")
            for (k, v) in headers where k.lowercased() != "range" {
                request.setValue(v, forHTTPHeaderField: k)
            }
            if let (body, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                data = body
            }
        }
        guard let data, !data.isEmpty else { return nil }
        guard let image = downsample(data: data, maxPixel: maxPixel) else { return nil }
        if let jpeg = image.jpegData(compressionQuality: 0.82) {
            try? jpeg.write(to: cache.coverFile(coverURL: coverURL), options: [.atomic])
            cache.pruneCovers()
        }
        return image
    }

    /// 本地封面读盘：先直读，失败再用书签做 security-scoped 读取（限定在书签根目录内）。
    nonisolated static func readLocalFile(url: URL, bookmarks: [String]) -> Data? {
        if let direct = try? Data(contentsOf: url), !direct.isEmpty { return direct }
        let target = url.standardizedFileURL.path
        for base64 in bookmarks {
            guard let resolved = LocalFolderClient.resolveBookmark(base64) else { continue }
            let root = resolved.url.standardizedFileURL.path
            let prefix = root.hasSuffix("/") ? root : root + "/"
            guard target == root || target.hasPrefix(prefix) else { continue }
            let started = resolved.url.startAccessingSecurityScopedResource()
            defer { if started { resolved.url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), !data.isEmpty { return data }
        }
        return nil
    }

    /// 640px 降采样（ImageIO 缩略图，不把原图整幅解码进内存）。
    nonisolated static func downsample(data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 清理缓存后可调用：释放内存图并允许重新下载。
    func clearMemory() {
        images.removeAll()
        diskMemCache.removeAll()
        loadedMissing.removeAll()
    }
}
