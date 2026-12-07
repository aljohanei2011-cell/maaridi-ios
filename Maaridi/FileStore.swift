import Foundation
import SwiftUI

struct Entry: Identifiable, Hashable {
    let url: URL; let isDir: Bool; let size: Int64; let date: Date; let cloud: Bool; let count: Int
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var ext: String { String(url.pathExtension.uppercased().prefix(4)) }
    func title(_ showExt: Bool) -> String { showExt || isDir ? name : url.deletingPathExtension().lastPathComponent }
}

enum FileSort: String, CaseIterable { case name, date, size, kind
    var title: String { ["name": "الاسم", "date": "الأحدث", "size": "الأكبر", "kind": "النوع"][rawValue]! }
}

/// A folder the user linked from the iPhone, iCloud Drive or another app.
struct Place: Identifiable, Codable, Hashable { var id = UUID(); var name: String; var bookmark: Data }
struct TrashItem: Identifiable, Codable, Hashable { var id = UUID(); var name: String; var origin: String; var date = Date() }

/// The app's own files live in Documents, so they also show in Apple's Files app.
@MainActor final class FileStore: ObservableObject {
    @Published private(set) var version = 0
    @Published private(set) var count = 0
    @Published private(set) var places: [Place] = []
    @Published private(set) var trash: [TrashItem] = []
    private(set) var resolved: [UUID: URL] = [:]
    nonisolated static let root = URL.documentsDirectory
    private let fm = FileManager.default
    private let home = URL.applicationSupportDirectory
    private var trashDir: URL { home.appendingPathComponent("Trash") }
    private var trashIndex: URL { trashDir.appendingPathComponent("index.json") }
    private var placesFile: URL { home.appendingPathComponent("places.json") }

    init() {
        try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: placesFile), let l = try? JSONDecoder().decode([Place].self, from: d) { places = l }
        if let d = try? Data(contentsOf: trashIndex), let l = try? JSONDecoder().decode([TrashItem].self, from: d) { trash = l }
        let old = trash.filter { $0.date < .now.addingTimeInterval(-30 * 86400) }
        for t in old { try? fm.removeItem(at: trashDir.appendingPathComponent(t.id.uuidString)) }
        if !old.isEmpty { trash.removeAll { old.contains($0) }; saveTrash() }
        for p in places { resolve(p) }
        reload()
    }

    func reload() {
        version += 1
        Task { let n = await Task.detached { () -> Int in
            var n = 0; let e = FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles)
            while let u = e?.nextObject() as? URL { if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { n += 1 } }
            return n
        }.value; count = n }
    }

    nonisolated static func path(_ u: URL) -> String { u.resolvingSymlinksInPath().standardizedFileURL.path }
    nonisolated static func owns(_ u: URL) -> Bool { let r = path(root); return path(u) == r || path(u).hasPrefix(r + "/") }

    // MARK: Reading

    nonisolated static func entry(_ u: URL) -> Entry {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey, .ubiquitousItemDownloadingStatusKey])
        let dir = v?.isDirectory == true && v?.isPackage != true
        let kids = dir ? ((try? FileManager.default.contentsOfDirectory(atPath: u.path))?.filter { !$0.hasPrefix(".") || $0.hasSuffix(".icloud") }.count ?? 0) : 0
        let away = v?.ubiquitousItemDownloadingStatus == .notDownloaded
        return Entry(url: u, isDir: dir, size: Int64(v?.fileSize ?? 0), date: v?.contentModificationDate ?? .distantPast, cloud: away, count: kids)
    }

    nonisolated static func list(_ dir: URL) throws -> [Entry] {
        var out: [Entry] = [], inner: Error?, outer: NSError?
        func read(_ d: URL) {
            do {
                for u in try FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil) {
                    let n = u.lastPathComponent
                    if n.hasPrefix("."), n.hasSuffix(".icloud") { out.append(Entry(url: d.appendingPathComponent(String(n.dropFirst().dropLast(7))), isDir: false, size: 0, date: .distantPast, cloud: true, count: 0)) }
                    else if !n.hasPrefix("."), !(n == "Inbox" && path(d) == path(root)) { out.append(entry(u)) }
                }
            } catch { inner = error }
        }
        // Only folders outside the app need to be coordinated with iCloud and other apps.
        if owns(dir) { read(dir) } else { NSFileCoordinator().coordinate(readingItemAt: dir, options: .withoutChanges, error: &outer, byAccessor: read) }
        if let e = outer ?? inner { throw e }
        return out
    }

    nonisolated static func search(_ dir: URL, _ q: String) -> [Entry] {
        var out: [Entry] = []; let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let u = e?.nextObject() as? URL, out.count < 300, !Task.isCancelled { if u.lastPathComponent.localizedStandardContains(q) { out.append(entry(u)) } }
        return out
    }

    nonisolated static func sort(_ l: [Entry], _ s: FileSort) -> [Entry] {
        func byName(_ a: Entry, _ b: Entry) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return l.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir }
            switch s {
            case .name: return byName(a, b)
            case .date: return a.date == b.date ? byName(a, b) : a.date > b.date
            case .size: return a.size == b.size ? byName(a, b) : a.size > b.size
            case .kind: return a.ext == b.ext ? byName(a, b) : a.ext < b.ext
            }
        }
    }

    /// Waits for iCloud to download the file when it is not on the iPhone yet.
    nonisolated static func prepare(_ u: URL) async throws -> URL {
        try await Task.detached {
            try? FileManager.default.startDownloadingUbiquitousItem(at: u)
            var e: NSError?; NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &e) { _ in }
            if let e { throw e }; return u
        }.value
    }

    // MARK: Changing

    private func free(_ dir: URL, _ name: String) -> URL {
        var u = dir.appendingPathComponent(name), n = 2; let base = u.deletingPathExtension().lastPathComponent, e = u.pathExtension
        while fm.fileExists(atPath: u.path) { u = dir.appendingPathComponent(e.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(e)"); n += 1 }
        return u
    }
    private func clean(_ s: String) -> String { s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". \n")) }

    private nonisolated static func shift(_ a: URL, _ b: URL) throws {
        var outer: NSError?, inner: Error?
        NSFileCoordinator().coordinate(writingItemAt: a, options: .forMoving, writingItemAt: b, options: [], error: &outer) { x, y in do { try FileManager.default.moveItem(at: x, to: y) } catch { inner = error } }
        if let e = outer ?? inner { throw e }
    }

    /// Returns how many files were copied in.
    func add(_ urls: [URL], to dir: URL? = nil) async -> Int {
        var n = 0
        for u in urls {
            let dest = free(dir ?? Self.root, u.lastPathComponent)
            let ok = await Task.detached { () -> Bool in
                let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
                var e: NSError?, done = false
                NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &e) { done = (try? FileManager.default.copyItem(at: $0, to: dest)) != nil }
                return done
            }.value
            if ok { n += 1 }
        }
        reload(); return n
    }
    func createFolder(_ name: String, in dir: URL) -> Bool {
        let c = clean(name); guard !c.isEmpty else { return false }
        let u = dir.appendingPathComponent(c); guard !fm.fileExists(atPath: u.path) else { return false }
        let ok = (try? fm.createDirectory(at: u, withIntermediateDirectories: false)) != nil; reload(); return ok
    }
    func rename(_ e: Entry, _ name: String, keepExt: Bool) -> Bool {
        var c = clean(name); if c.isEmpty { return false }
        let x = e.url.pathExtension; if keepExt, !e.isDir, !x.isEmpty { c += ".\(x)" }
        if c == e.name { return true }
        let u = e.url.deletingLastPathComponent().appendingPathComponent(c); if fm.fileExists(atPath: u.path) { return false }
        let ok = (try? Self.shift(e.url, u)) != nil; reload(); return ok
    }
    /// Returns how many items were moved or copied.
    func transfer(_ urls: [URL], to dir: URL, copy: Bool) async -> Int {
        var n = 0
        for u in urls {
            let here = Self.path(u.deletingLastPathComponent()) == Self.path(dir), inside = (Self.path(dir) + "/").hasPrefix(Self.path(u) + "/")
            if inside || (here && !copy) { continue }
            let dest = free(dir, u.lastPathComponent)
            let ok = await Task.detached { () -> Bool in
                if !copy { return (try? Self.shift(u, dest)) != nil }
                var e: NSError?, done = false; NSFileCoordinator().coordinate(readingItemAt: u, options: [], error: &e) { done = (try? FileManager.default.copyItem(at: $0, to: dest)) != nil }; return done
            }.value
            if ok { n += 1 }
        }
        reload(); return n
    }

    /// The app's own items go to a 30-day trash. Items in linked folders are removed for good, after the user confirms.
    func delete(_ urls: [URL]) async -> (removed: Int, undo: (() -> Void)?) {
        var items: [TrashItem] = [], n = 0
        for u in urls {
            if Self.owns(u) {
                guard Self.path(u) != Self.path(Self.root) else { continue }
                let origin = String(Self.path(u.deletingLastPathComponent()).dropFirst(Self.path(Self.root).count)), t = TrashItem(name: u.lastPathComponent, origin: origin), d = trashDir.appendingPathComponent(t.id.uuidString)
                guard (try? fm.createDirectory(at: d, withIntermediateDirectories: true)) != nil, (try? Self.shift(u, d.appendingPathComponent(t.name))) != nil else { continue }
                trash.insert(t, at: 0); items.append(t); n += 1
            } else {
                let ok = await Task.detached { () -> Bool in var e: NSError?, done = false; NSFileCoordinator().coordinate(writingItemAt: u, options: .forDeleting, error: &e) { done = (try? FileManager.default.removeItem(at: $0)) != nil }; return done }.value
                if ok { n += 1 }
            }
        }
        saveTrash(); reload()
        return (n, items.isEmpty ? nil : { [weak self] in for t in items { self?.restore(t) } })
    }
    @discardableResult func restore(_ t: TrashItem) -> Bool {
        let d = trashDir.appendingPathComponent(t.id.uuidString), dir = t.origin.isEmpty ? Self.root : Self.root.appendingPathComponent(t.origin)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        guard (try? Self.shift(d.appendingPathComponent(t.name), free(dir, t.name))) != nil else { return false }
        try? fm.removeItem(at: d); trash.removeAll { $0.id == t.id }; saveTrash(); reload(); return true
    }
    func erase(_ l: [TrashItem]) { for t in l { try? fm.removeItem(at: trashDir.appendingPathComponent(t.id.uuidString)) }; trash.removeAll { l.contains($0) }; saveTrash() }
    private func saveTrash() { if let d = try? JSONEncoder().encode(trash) { try? d.write(to: trashIndex, options: .atomic) } }

    // MARK: Linked folders

    private func resolve(_ p: Place) {
        var stale = false
        guard let u = try? URL(resolvingBookmarkData: p.bookmark, bookmarkDataIsStale: &stale) else { return }
        guard u.startAccessingSecurityScopedResource() else { return }
        resolved[p.id] = u
        if stale, let b = try? u.bookmarkData(), let i = places.firstIndex(where: { $0.id == p.id }) { places[i].bookmark = b; savePlaces() }
    }
    func link(_ u: URL) -> Bool {
        let s = u.startAccessingSecurityScopedResource(); defer { if s { u.stopAccessingSecurityScopedResource() } }
        if resolved.values.contains(where: { Self.path($0) == Self.path(u) }) { return true }
        guard let b = try? u.bookmarkData() else { return false }
        let name = (try? u.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? u.lastPathComponent
        let p = Place(name: name, bookmark: b); places.append(p); resolve(p); savePlaces(); reload(); return resolved[p.id] != nil
    }
    func unlink(_ p: Place) { resolved[p.id]?.stopAccessingSecurityScopedResource(); resolved[p.id] = nil; places.removeAll { $0.id == p.id }; savePlaces() }
    private func savePlaces() { if let d = try? JSONEncoder().encode(places) { try? d.write(to: placesFile, options: .atomic) } }
}
