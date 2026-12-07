import Foundation
import SwiftUI

struct FileItem: Identifiable, Hashable {
    let url: URL; let size: Int64
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var ext: String { String(url.pathExtension.uppercased().prefix(4)) }
    func title(_ showExt: Bool) -> String { showExt ? name : url.deletingPathExtension().lastPathComponent }
}
struct FolderItem: Identifiable, Hashable {
    let url: URL; let files: [FileItem]
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
}

/// Files live in the app's Documents folder, so they also show in Apple's Files app.
@MainActor final class FileStore: ObservableObject {
    @Published private(set) var folders: [FolderItem] = []
    @Published private(set) var loose: [FileItem] = []
    let root = URL.documentsDirectory
    private let fm = FileManager.default
    private var trash: URL { fm.temporaryDirectory.appendingPathComponent("Trash") }
    var total: Int64 { loose.reduce(0) { $0 + $1.size } + folders.reduce(0) { $0 + $1.size } }
    var count: Int { loose.count + folders.reduce(0) { $0 + $1.files.count } }

    init() { try? fm.removeItem(at: trash); reload() }

    func reload() {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        func items(_ u: URL) -> [URL] { (try? fm.contentsOfDirectory(at: u, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? [] }
        func isDir(_ u: URL) -> Bool { (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false }
        func file(_ u: URL) -> FileItem { FileItem(url: u, size: Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)) }
        func sorted(_ l: [FileItem]) -> [FileItem] { l.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
        let all = items(root)
        loose = sorted(all.filter { !isDir($0) }.map(file))
        folders = all.filter(isDir).map { d in FolderItem(url: d, files: sorted(items(d).filter { !isDir($0) }.map(file))) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func free(_ dir: URL, _ name: String) -> URL {
        var u = dir.appendingPathComponent(name), n = 2; let base = u.deletingPathExtension().lastPathComponent, e = u.pathExtension
        while fm.fileExists(atPath: u.path) { u = dir.appendingPathComponent(e.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(e)"); n += 1 }
        return u
    }
    /// Returns how many files were copied in.
    func add(_ urls: [URL], to dir: URL? = nil) -> Int {
        var n = 0
        for u in urls {
            let ok = u.startAccessingSecurityScopedResource(); defer { if ok { u.stopAccessingSecurityScopedResource() } }
            if (try? fm.copyItem(at: u, to: free(dir ?? root, u.lastPathComponent))) != nil { n += 1 }
        }
        reload(); return n
    }
    @discardableResult func createFolder(_ name: String) -> Bool {
        let clean = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
        guard !clean.isEmpty, !fm.fileExists(atPath: root.appendingPathComponent(clean).path) else { return false }
        let ok = (try? fm.createDirectory(at: root.appendingPathComponent(clean), withIntermediateDirectories: false)) != nil; reload(); return ok
    }
    /// Moves and returns an undo action, or nil when the move failed.
    func move(_ from: URL, into dir: URL) -> (() -> Void)? {
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = free(dir, from.lastPathComponent)
        guard (try? fm.moveItem(at: from, to: dest)) != nil else { return nil }
        reload()
        return { [weak self] in guard let self else { return }; try? self.fm.moveItem(at: dest, to: self.free(from.deletingLastPathComponent(), from.lastPathComponent)); self.reload() }
    }
    func delete(_ url: URL) -> (() -> Void)? { move(url, into: trash.appendingPathComponent(UUID().uuidString)) }
}
