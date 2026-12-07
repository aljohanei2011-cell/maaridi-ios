import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// Files are sealed with AES-GCM in 2 MB pieces. Each piece is tied to its file, its position and whether it is the last.
enum VaultCrypto {
    enum Failure: LocalizedError { case damaged, random; var errorDescription: String? { "تعذّرت قراءة ملف من الخزنة." } }
    private static let piece = 2 << 20

    private static func aad(_ head: Data, _ i: UInt64, _ last: Bool) -> Data { var d = head; withUnsafeBytes(of: i.littleEndian) { d.append(contentsOf: $0) }; d.append(last ? 1 : 0); return d }
    static func random(_ n: Int) throws -> Data { var d = Data(count: n); guard d.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, n, $0.baseAddress!) }) == errSecSuccess else { throw Failure.random }; return d }

    /// Encrypts, then reads the result back and compares it with the source before returning.
    static func encrypt(_ src: URL, to dst: URL, key: SymmetricKey) throws {
        let head = try random(16)
        FileManager.default.createFile(atPath: dst.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
        let i = try FileHandle(forReadingFrom: src), o = try FileHandle(forWritingTo: dst); defer { try? i.close(); try? o.close() }
        try o.write(contentsOf: head)
        var hash = SHA256(), n: UInt64 = 0, part = try i.read(upToCount: piece) ?? Data(), end = false
        while !end {
            try autoreleasepool {
                let next = try i.read(upToCount: piece) ?? Data(); end = next.isEmpty; hash.update(data: part)
                let box = try AES.GCM.seal(part, using: key, authenticating: aad(head, n, end)).combined!
                try o.write(contentsOf: withUnsafeBytes(of: UInt32(box.count).littleEndian) { Data($0) }); try o.write(contentsOf: box); part = next; n += 1
            }
        }
        try o.synchronize()
        var check = SHA256(); try read(dst, key: key) { check.update(data: $0) }
        guard Data(check.finalize()) == Data(hash.finalize()) else { throw Failure.damaged }
    }

    static func read(_ src: URL, key: SymmetricKey, each: (Data) throws -> Void) throws {
        let i = try FileHandle(forReadingFrom: src); defer { try? i.close() }
        guard let head = try i.read(upToCount: 16), head.count == 16 else { throw Failure.damaged }
        var n: UInt64 = 0, next = try i.read(upToCount: 4) ?? Data()
        guard next.count == 4 else { throw Failure.damaged }
        while next.count == 4 {
            try autoreleasepool {
                let size = next.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
                guard size <= piece + 64, let box = try i.read(upToCount: size), box.count == size else { throw Failure.damaged }
                next = try i.read(upToCount: 4) ?? Data()
                try each(try AES.GCM.open(AES.GCM.SealedBox(combined: box), using: key, authenticating: aad(head, n, next.isEmpty))); n += 1
            }
        }
        guard next.isEmpty else { throw Failure.damaged }
    }

    static func decrypt(_ src: URL, to dst: URL, key: SymmetricKey) throws {
        FileManager.default.createFile(atPath: dst.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete])
        let o = try FileHandle(forWritingTo: dst); defer { try? o.close() }
        do { try read(src, key: key) { try o.write(contentsOf: $0) } } catch { try? FileManager.default.removeItem(at: dst); throw error }
    }

    static func derive(_ phrase: String, salt: Data, rounds: Int) -> SymmetricKey {
        var out = Data(count: 32); let p = Array(phrase.precomposedStringWithCompatibilityMapping.utf8)
        _ = out.withUnsafeMutableBytes { o in salt.withUnsafeBytes { s in p.withUnsafeBytes { b in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), b.baseAddress?.assumingMemoryBound(to: CChar.self), p.count, s.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), o.baseAddress?.assumingMemoryBound(to: UInt8.self), 32)
        } } }
        return SymmetricKey(data: out)
    }
}

/// The vault key sits in the Keychain behind Face ID or the iPhone passcode.
enum VaultKeychain {
    private static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "maaridi.vault", kSecAttrAccount as String: "key"]
    @discardableResult static func save(_ key: SymmetricKey) -> Bool {
        guard let ac = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, nil) else { return false }
        SecItemDelete(query as CFDictionary)
        var q = query; q[kSecAttrAccessControl as String] = ac; q[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func load(_ context: LAContext) -> SymmetricKey? {
        var q = query; q[kSecReturnData as String] = true; q[kSecUseAuthenticationContext as String] = context
        var r: CFTypeRef?; guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return SymmetricKey(data: d)
    }
}
