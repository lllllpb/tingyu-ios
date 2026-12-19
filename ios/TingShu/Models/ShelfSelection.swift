import Foundation

/// 书架多选模式状态（纯逻辑，可 Linux 单测）。
struct ShelfSelectionState: Equatable {
    var isSelecting: Bool = false
    var selectedIds: [String] = []

    var count: Int { selectedIds.count }
    var canScrape: Bool { isSelecting && !selectedIds.isEmpty }
    var canRemove: Bool { isSelecting && !selectedIds.isEmpty }
    var canMerge: Bool { isSelecting && selectedIds.count >= 2 }

    mutating func enter() {
        isSelecting = true
        selectedIds = []
    }

    mutating func exit() {
        isSelecting = false
        selectedIds = []
    }

    func isSelected(_ bookId: String) -> Bool {
        selectedIds.contains(bookId)
    }

    mutating func toggle(bookId: String) {
        if let idx = selectedIds.firstIndex(of: bookId) {
            selectedIds.remove(at: idx)
        } else {
            selectedIds.append(bookId)
        }
    }

    /// 按书架顺序取选中的书。
    func selectedBooks(in books: [Book]) -> [Book] {
        books.filter { selectedIds.contains($0.id) }
    }
}

/// 书架多选合并参数（复用 FolderMergeSheet / LibraryService.mergeFolders）。
struct ShelfMergePlan: Equatable {
    var sourceId: String
    var parentPath: String
    var parentName: String
    var parentDirId: String?
    var selections: [FolderMergeSelection]
}

extension ShelfMergePlan {
    /// 同来源、至少 2 本、且不是手动合并书（merge- 合成 dirId 无法再按目录列音频）才可合并。
    static func build(books: [Book], selectedIds: [String]) -> ShelfMergePlan? {
        guard selectedIds.count >= 2 else { return nil }
        let chosen = books.filter { selectedIds.contains($0.id) }
        guard chosen.count >= 2 else { return nil }
        let sourceId = chosen[0].sourceId
        var seen = Set<String>()
        var selections: [FolderMergeSelection] = []
        for book in chosen {
            guard book.sourceId == sourceId else { return nil }
            let dirId = book.dirId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !dirId.isEmpty, !dirId.hasPrefix("merge-") else { return nil }
            guard seen.insert(dirId).inserted else { continue }
            let name = book.folderName.isEmpty ? book.displayTitle : book.folderName
            selections.append(FolderMergeSelection(dirId: dirId, dirPath: book.dirPath, name: name))
        }
        guard selections.count >= 2 else { return nil }
        let parent = FolderMergePaths.commonParent(of: selections.map { $0.dirPath })
        return ShelfMergePlan(
            sourceId: sourceId,
            parentPath: parent.path,
            parentName: parent.name,
            parentDirId: nil,
            selections: selections
        )
    }
}
