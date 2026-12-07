import CoreLocation
import CryptoKit
import LocalAuthentication
import Photos
import SwiftUI

struct VaultItem: Codable, Identifiable, Equatable {
    struct Part: Codable, Equatable { var type: Int; var file: String; var name: String }
    enum Kind: String, Codable { case photo, video, file }
    var id = UUID(); var kind: Kind; var name: String; var date: Date?; var favorite = false; var lat: Double?; var lon: Double?; var duration = 0.0; var bytes: Int64 = 0; var parts: [Part] = []
}

@MainActor final class VaultStore: ObservableObject {
    enum Unlock { case open, cancelled, needsPhrase }
    private struct KeyFile: Codable { var salt: Data; var rounds: Int; var wrapped: Data }
    @Published private(set) var items: [VaultItem] = []
    @Published private(set) var isOpen = false
    @Published private(set) var exists = false
    private var key: SymmetricKey?
    nonisolated static let dir = URL.applicationSupportDirectory.appendingPathComponent("Vault")
    nonisolated static let temp = FileManager.default.temporaryDirectory.appendingPathComponent("VaultOpen")
    private var keyFile: URL { Self.dir.appendingPathComponent("key.json") }
    private var index: URL { Self.dir.appendingPathComponent("index.enc") }

    init() { exists = FileManager.default.fileExists(atPath: keyFile.path); Self.clearTemp() }
    nonisolated static func clearTemp() { try? FileManager.default.removeItem(at: temp) }

    func create(_ phrase: String) async throws {
        let k = SymmetricKey(size: .bits256), salt = try VaultCrypto.random(16), rounds = 600_000
        let w = await Task.detached { VaultCrypto.derive(phrase, salt: salt, rounds: rounds) }.value
        let wrapped = try AES.GCM.seal(k.withUnsafeBytes { Data($0) }, using: w).combined!
        try FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        key = k; items = []; try saveIndex()
        try JSONEncoder().encode(KeyFile(salt: salt, rounds: rounds, wrapped: wrapped)).write(to: keyFile, options: .atomic)
        VaultKeychain.save(k); exists = true; isOpen = true
    }
    func unlock() async -> Unlock {
        if isOpen { return .open }
        let c = LAContext()
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return .needsPhrase }
        guard await SystemPrompt.during({ (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "فتح الخزنة الخاصة")) == true }) else { return .cancelled }
        guard let k = VaultKeychain.load(c) else { return .needsPhrase }
        return open(k) ? .open : .needsPhrase
    }
    func unlock(phrase: String) async -> Bool {
        guard let d = try? Data(contentsOf: keyFile), let f = try? JSONDecoder().decode(KeyFile.self, from: d) else { return false }
        let w = await Task.detached { VaultCrypto.derive(phrase, salt: f.salt, rounds: f.rounds) }.value
        guard let box = try? AES.GCM.SealedBox(combined: f.wrapped), let raw = try? AES.GCM.open(box, using: w) else { return false }
        let k = SymmetricKey(data: raw); guard open(k) else { return false }; VaultKeychain.save(k); return true
    }
    private func open(_ k: SymmetricKey) -> Bool {
        guard let d = try? Data(contentsOf: index), let box = try? AES.GCM.SealedBox(combined: d), let raw = try? AES.GCM.open(box, using: k), let l = try? JSONDecoder().decode([VaultItem].self, from: raw) else { return false }
        key = k; items = l; isOpen = true; return true
    }
    func lock() { key = nil; items = []; isOpen = false; Self.clearTemp() }
    private func saveIndex() throws { try saveIndex(items) }
    private func saveIndex(_ l: [VaultItem]) throws {
        guard let key else { throw VaultCrypto.Failure.damaged }
        try AES.GCM.seal(JSONEncoder().encode(l), using: key).combined!.write(to: index, options: [.atomic, .completeFileProtection])
    }
    private func insert(_ i: VaultItem) throws { let l = [i] + items; try saveIndex(l); items = l }
    private func drop(_ i: VaultItem) throws { let l = items.filter { $0.id != i.id }; try saveIndex(l); items = l; try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(i.id.uuidString)) }

    /// Copies every original resource (Live Photo video and edits too), so restoring brings back the same item.
    func add(_ a: PHAsset) async throws {
        guard let key else { throw VaultCrypto.Failure.damaged }
        // iOS removes a whole burst with its main photo, and only that photo could be saved here.
        guard a.burstIdentifier == nil else { throw VaultCrypto.Failure.damaged }
        let res = PHAssetResource.assetResources(for: a); guard !res.isEmpty else { throw VaultCrypto.Failure.damaged }
        var item = VaultItem(kind: a.mediaType == .video ? .video : .photo, name: res[0].originalFilename, date: a.creationDate, favorite: a.isFavorite, lat: a.location?.coordinate.latitude, lon: a.location?.coordinate.longitude, duration: a.duration)
        let thumb = await PhotoLibrary.thumbnail(a, side: 600, network: true)?.jpegData(compressionQuality: 0.8)
        let home = Self.dir.appendingPathComponent(item.id.uuidString), id = item.id
        do {
            let (parts, bytes) = try await Task.detached { () -> ([VaultItem.Part], Int64) in
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true); try FileManager.default.createDirectory(at: Self.temp, withIntermediateDirectories: true)
                var parts: [VaultItem.Part] = [], total: Int64 = 0
                for (n, r) in res.enumerated() {
                    let t = Self.temp.appendingPathComponent("\(id)-\(n)"); defer { try? FileManager.default.removeItem(at: t) }
                    try await PhotoLibrary.write(r, to: t); total += Int64((try? t.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                    try VaultCrypto.encrypt(t, to: home.appendingPathComponent("\(n).enc"), key: key)
                    parts.append(.init(type: r.type.rawValue, file: "\(n).enc", name: r.originalFilename))
                }
                if let thumb { try AES.GCM.seal(thumb, using: key).combined!.write(to: home.appendingPathComponent("thumb"), options: .completeFileProtection) }
                return (parts, total)
            }.value
            item.parts = parts; item.bytes = bytes; try insert(item)
        } catch { try? FileManager.default.removeItem(at: home); throw error }
    }

    func add(file: URL) async throws {
        guard let key else { throw VaultCrypto.Failure.damaged }
        var item = VaultItem(kind: .file, name: file.lastPathComponent, date: .now); let home = Self.dir.appendingPathComponent(item.id.uuidString)
        do {
            try await Task.detached { try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true); try VaultCrypto.encrypt(file, to: home.appendingPathComponent("0.enc"), key: key) }.value
            item.bytes = Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0); item.parts = [.init(type: 0, file: "0.enc", name: item.name)]; try insert(item)
        } catch { try? FileManager.default.removeItem(at: home); throw error }
        try FileManager.default.removeItem(at: file)
    }

    func thumb(_ i: VaultItem) -> UIImage? {
        guard let key, let d = try? Data(contentsOf: Self.dir.appendingPathComponent(i.id.uuidString).appendingPathComponent("thumb")), let b = try? AES.GCM.SealedBox(combined: d), let r = try? AES.GCM.open(b, using: key) else { return nil }
        return UIImage(data: r)
    }

    private func unpack(_ i: VaultItem, _ parts: [VaultItem.Part]) async throws -> [URL] {
        guard let key else { throw VaultCrypto.Failure.damaged }
        let home = Self.dir.appendingPathComponent(i.id.uuidString)
        return try await Task.detached {
            try parts.map { p in
                let d = Self.temp.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                let u = d.appendingPathComponent(p.name); try VaultCrypto.decrypt(home.appendingPathComponent(p.file), to: u, key: key); return u
            }
        }.value
    }
    private func main(_ i: VaultItem) -> VaultItem.Part? {
        let want: [PHAssetResourceType] = i.kind == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        return want.lazy.compactMap { t in i.parts.first { $0.type == t.rawValue } }.first ?? i.parts.first
    }
    /// A readable copy for Quick Look. It is erased when the vault locks.
    func preview(_ i: VaultItem) async throws -> URL { guard let p = main(i), let u = try await unpack(i, [p]).first else { throw VaultCrypto.Failure.damaged }; return u }

    /// Returns false when iOS took back only the main version. The vault then keeps its full copy.
    func restore(_ i: VaultItem, files: FileStore) async throws -> Bool {
        var whole = true
        if i.kind == .file {
            guard let u = try await unpack(i, i.parts).first, await files.add([u]) == 1 else { throw VaultCrypto.Failure.damaged }
        } else {
            var parts = i.parts
            if parts.count > 1, !PHAssetCreationRequest.supportsAssetResourceTypes(parts.map { NSNumber(value: $0.type) }) {
                whole = false; guard let m = main(i) else { throw VaultCrypto.Failure.damaged }; var one = m; one.type = (i.kind == .video ? PHAssetResourceType.video : .photo).rawValue; parts = [one]
                if m.type == PHAssetResourceType.photo.rawValue, let v = i.parts.first(where: { $0.type == PHAssetResourceType.pairedVideo.rawValue }) { parts.append(v) }
            }
            let urls = try await unpack(i, parts), list = Array(zip(parts, urls))
            try await PHPhotoLibrary.shared().performChanges {
                let r = PHAssetCreationRequest.forAsset(); r.creationDate = i.date; r.isFavorite = i.favorite
                if let a = i.lat, let b = i.lon { r.location = CLLocation(latitude: a, longitude: b) }
                for (p, u) in list { let o = PHAssetResourceCreationOptions(); o.originalFilename = p.name; r.addResource(with: PHAssetResourceType(rawValue: p.type) ?? .photo, fileURL: u, options: o) }
            }
            for u in urls { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        }
        if whole { try drop(i) }
        return whole
    }
    func delete(_ i: VaultItem) { try? drop(i) }

    // MARK: Recovery phrase and backup

    func changePhrase(_ phrase: String) async throws {
        guard let key else { throw VaultCrypto.Failure.damaged }
        let salt = try VaultCrypto.random(16), rounds = 600_000, w = await Task.detached { VaultCrypto.derive(phrase, salt: salt, rounds: rounds) }.value
        try JSONEncoder().encode(KeyFile(salt: salt, rounds: rounds, wrapped: AES.GCM.seal(key.withUnsafeBytes { Data($0) }, using: w).combined!)).write(to: keyFile, options: .atomic)
    }

    /// One file holding the vault exactly as it is stored: already encrypted, opened by the recovery phrase.
    func backup() async throws -> URL {
        guard isOpen else { throw VaultCrypto.Failure.damaged }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmm"
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("Maaridi-Vault-\(f.string(from: .now)).maaridivault")
        var names = ["key.json", "index.enc"]; for i in items { names += (i.parts.map(\.file) + ["thumb"]).map { "\(i.id.uuidString)/\($0)" } }
        let list = names
        try await Task.detached { try VaultArchive.pack(Self.dir, list, to: out) }.value; return out
    }

    /// Brings back a backup. With no vault yet it becomes the vault; otherwise its items are added to the open one.
    func restoreBackup(_ url: URL, phrase: String) async throws -> Int {
        let fm = FileManager.default, box = Self.temp.appendingPathComponent(UUID().uuidString); defer { try? fm.removeItem(at: box) }
        try await Task.detached {
            let s = url.startAccessingSecurityScopedResource(); defer { if s { url.stopAccessingSecurityScopedResource() } }
            var e: NSError?, inner: Error?; NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &e) { u in do { try VaultArchive.unpack(u, to: box) } catch { inner = error } }
            if let x = e ?? inner { throw x }
        }.value
        let f = try JSONDecoder().decode(KeyFile.self, from: Data(contentsOf: box.appendingPathComponent("key.json"))); guard (1...5_000_000).contains(f.rounds) else { throw VaultCrypto.Failure.damaged }
        let w = await Task.detached { VaultCrypto.derive(phrase, salt: f.salt, rounds: f.rounds) }.value
        guard let raw = try? AES.GCM.open(AES.GCM.SealedBox(combined: f.wrapped), using: w) else { throw VaultArchive.Failure.phrase }
        let old = SymmetricKey(data: raw), theirs = try JSONDecoder().decode([VaultItem].self, from: AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: box.appendingPathComponent("index.enc"))), using: old))
        for i in theirs { for p in i.parts where !fm.fileExists(atPath: box.appendingPathComponent(i.id.uuidString).appendingPathComponent(p.file).path) { throw VaultCrypto.Failure.damaged } }
        if !exists {
            try? fm.removeItem(at: Self.dir); try fm.createDirectory(at: Self.dir.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.moveItem(at: box, to: Self.dir)
            exists = true; guard open(old) else { throw VaultCrypto.Failure.damaged }; VaultKeychain.save(old); return theirs.count
        }
        guard let key else { throw VaultCrypto.Failure.damaged }
        var n = 0
        for i in theirs.reversed() where !items.contains(where: { $0.id == i.id }) {
            let from = box.appendingPathComponent(i.id.uuidString), home = Self.dir.appendingPathComponent(i.id.uuidString)
            do {
                try await Task.detached {
                    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
                    for p in i.parts { let t = box.appendingPathComponent("plain"); defer { try? FileManager.default.removeItem(at: t) }; try VaultCrypto.decrypt(from.appendingPathComponent(p.file), to: t, key: old); try VaultCrypto.encrypt(t, to: home.appendingPathComponent(p.file), key: key) }
                    if let d = try? Data(contentsOf: from.appendingPathComponent("thumb")), let x = try? AES.GCM.open(AES.GCM.SealedBox(combined: d), using: old) { try AES.GCM.seal(x, using: key).combined!.write(to: home.appendingPathComponent("thumb"), options: .completeFileProtection) }
                }.value
                try insert(i); n += 1
            } catch { try? fm.removeItem(at: home); throw error }
        }
        return n
    }
    #if DEBUG
    func wipe() { lock(); try? FileManager.default.removeItem(at: Self.dir); exists = false }
    #endif
}

/// A plain container: magic, then for each file its name, length and bytes.
enum VaultArchive {
    enum Failure: LocalizedError { case format, phrase; var errorDescription: String? { self == .phrase ? "كلمة الاسترداد غير صحيحة." : "هذا الملف ليس نسخة سليمة من خزنة معرضي." } }
    private static let magic = Data("MAARIDI-VAULT-1".utf8)
    private static func bytes(_ n: UInt64) -> Data { withUnsafeBytes(of: n.littleEndian) { Data($0) } }

    static func pack(_ dir: URL, _ names: [String], to out: URL) throws {
        FileManager.default.createFile(atPath: out.path, contents: nil); let o = try FileHandle(forWritingTo: out); defer { try? o.close() }
        try o.write(contentsOf: magic)
        for n in names {
            let u = dir.appendingPathComponent(n); if n.hasSuffix("/thumb"), !FileManager.default.fileExists(atPath: u.path) { continue }
            let i = try FileHandle(forReadingFrom: u); defer { try? i.close() }; let size = try i.seekToEnd(); try i.seek(toOffset: 0)
            try o.write(contentsOf: bytes(UInt64(n.utf8.count))); try o.write(contentsOf: Data(n.utf8)); try o.write(contentsOf: bytes(size))
            var more = true; while more { try autoreleasepool { let d = try i.read(upToCount: 1 << 20) ?? Data(); more = !d.isEmpty; try o.write(contentsOf: d) } }
        }
        try o.write(contentsOf: bytes(0)); try o.synchronize()
    }

    static func unpack(_ src: URL, to dir: URL) throws {
        let i = try FileHandle(forReadingFrom: src); defer { try? i.close() }; let fm = FileManager.default
        func take(_ n: Int) throws -> Data { let d = try i.read(upToCount: n) ?? Data(); guard d.count == n else { throw Failure.format }; return d }
        func number() throws -> UInt64 { try take(8).enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) } }
        guard try take(magic.count) == magic else { throw Failure.format }; try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        while true {
            let l = try number(); if l == 0 { return }; guard l < 100, let n = String(data: try take(Int(l)), encoding: .utf8) else { throw Failure.format }
            // Only the names a vault uses are accepted, so a crafted file cannot write elsewhere.
            guard n.wholeMatch(of: #/key\.json|index\.enc|[0-9A-F-]{36}/([0-9]{1,3}\.enc|thumb)/#) != nil else { throw Failure.format }
            let u = dir.appendingPathComponent(n); try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard fm.createFile(atPath: u.path, contents: nil) else { throw Failure.format }; let o = try FileHandle(forWritingTo: u); defer { try? o.close() }
            var left = try number(); while left > 0 { try autoreleasepool { let d = try take(Int(min(left, 1 << 20))); try o.write(contentsOf: d); left -= UInt64(d.count) } }
        }
    }
}
