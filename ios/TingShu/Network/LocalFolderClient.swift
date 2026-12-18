import Foundation

/// 本地文件夹（iOS 对应 Android SAF）：security-scoped bookmark 持久化 + 过期刷新。
final class LocalFolderClient {

    enum LocalError: LocalizedError {
        case invalidBookmark
        case accessDenied

        var errorDescription: String? {
            switch self {
            case .invalidBookmark: return "文件夹授权已失效，请删除后重新添加"
            case .accessDenied: return "无法访问所选文件夹"
            }
        }
    }

    /// 从文档选择器返回的 URL 生成 bookmark（iOS 上自动是 security-scoped）。
    static func makeBookmark(for url: URL) -> String? {
        let started = url.startAccessingSecurityScopedResource()
        defer { if started { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return nil
        }
        return data.base64EncodedString()
    }

    static func resolveBookmark(_ base64: String) -> (url: URL, stale: Bool)? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        var stale = false
        do {
            let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
            return (url, stale)
        } catch {
            return nil
        }
    }

    /// 列出目录（`path == nil` 时为书签根目录）。返回条目的 `path` 是绝对路径。
    func list(bookmarkBase64: String, path: String?) throws -> (items: [MediaItem], refreshedBookmark: String?) {
        guard let resolved = Self.resolveBookmark(bookmarkBase64) else { throw LocalError.invalidBookmark }
        let root = resolved.url
        let started = root.startAccessingSecurityScopedResource()
        defer { if started { root.stopAccessingSecurityScopedResource() } }

        let target: URL
        if let path, !path.isEmpty {
            target = URL(fileURLWithPath: path)
            // 前缀校验必须带路径分隔符：/a/b 不能匹配 /a/bc（M1.1）
            let targetPath = target.standardizedFileURL.path
            let rootPath = root.standardizedFileURL.path
            let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
            guard targetPath == rootPath || targetPath.hasPrefix(rootPrefix) else {
                throw LocalError.accessDenied
            }
        } else {
            target = root
        }

        let fm = FileManager.default
        let urls = try fm.contentsOfDirectory(
            at: target,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        var items: [MediaItem] = []
        for url in urls {
            let name = url.lastPathComponent
            if name.hasPrefix(".") { continue }
            let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = values?.isDirectory ?? false
            let ext = url.pathExtension.lowercased()
            // 保留目录自带封面图片（jpg/png/webp），供 pickFolderCover 使用，与夸克/WebDAV 行为一致
            let isImage = ["jpg", "jpeg", "png", "webp"].contains(ext)
            if !isDir && !AudioExt.isAudio(ext) && !isImage { continue }
            let mtime = Int64((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            items.append(MediaItem(
                id: url.path,
                name: name,
                dir: isDir,
                path: url.path,
                size: Int64(values?.fileSize ?? 0),
                mtime: mtime,
                ext: ext,
                documentId: url.path
            ))
        }
        var refreshed: String?
        if resolved.stale {
            refreshed = Self.makeBookmark(for: root)
        }
        return (items, refreshed)
    }

    /// 读取本地图片等文件：先直读，失败再在书签根目录内做 security-scoped 读取。
    static func readFileData(at url: URL, bookmarks: [String]) -> Data? {
        if let direct = try? Data(contentsOf: url), !direct.isEmpty { return direct }
        let target = url.standardizedFileURL.path
        for base64 in bookmarks {
            guard let resolved = resolveBookmark(base64) else { continue }
            let root = resolved.url.standardizedFileURL.path
            let prefix = root.hasSuffix("/") ? root : root + "/"
            guard target == root || target.hasPrefix(prefix) else { continue }
            let started = resolved.url.startAccessingSecurityScopedResource()
            defer { if started { resolved.url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), !data.isEmpty { return data }
        }
        return nil
    }

    /// 校验书签仍可用，并返回根目录路径。
    func rootPath(bookmarkBase64: String) -> String? {
        guard let resolved = Self.resolveBookmark(bookmarkBase64) else { return nil }
        let started = resolved.url.startAccessingSecurityScopedResource()
        defer { if started { resolved.url.stopAccessingSecurityScopedResource() } }
        return resolved.url.path
    }
}
