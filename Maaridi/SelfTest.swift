import AVFoundation
import CryptoKit
import Photos
import UIKit

/// Runs only with the -selftest launch argument in debug builds: makes a real Live Photo and round-trips the encryption.
enum SelfTest {
    /// -seedfiles fills the app's folder with nested sample files for the interface tests.
    static func seed() {
        #if DEBUG
        guard CommandLine.arguments.contains("-seedfiles") else { return }
        let r = FileStore.root, fm = FileManager.default; try? fm.createDirectory(at: r.appendingPathComponent("السفر/الفنادق"), withIntermediateDirectories: true); try? fm.createDirectory(at: r.appendingPathComponent("العمل"), withIntermediateDirectories: true)
        for (p, t) in [("السفر/الفنادق/حجز الرياض.txt", "حجز"), ("السفر/خطة الرحلة.txt", "خطة"), ("أفكار.txt", "أفكار"), ("قائمة المشتريات.txt", "تمر\nهيل")] { try? t.write(to: r.appendingPathComponent(p), atomically: true, encoding: .utf8) }
        #endif
    }
    static func runIfAsked() async {
        #if DEBUG
        guard let i = CommandLine.arguments.firstIndex(of: "-selftest"), CommandLine.arguments.count > i + 1 else { return }
        let out = URL.cachesDirectory.appendingPathComponent("selftest.txt"); var log = ""
        func note(_ s: String) { log += s + "\n"; try? log.write(to: out, atomically: true, encoding: .utf8) }
        do {
            let src = URL(fileURLWithPath: CommandLine.arguments[i + 1]), f = try await LivePhotoMaker.make(asset: AVURLAsset(url: src), start: 0.5, end: 3.5, framing: Framing()) { _ in }
            let v = AVURLAsset(url: f.video), t = try await v.loadTracks(withMediaType: .video)[0], m = try await v.loadTracks(withMediaType: .metadata)
            let (size, fps) = try await t.load(.naturalSize, .nominalFrameRate), len = try await t.load(.timeRange).duration.seconds
            note("video \(Int(size.width))x\(Int(size.height)) fps \(Int(fps.rounded())) length \(String(format: "%.3f", len)) metadata tracks \(m.count)")
            let live: PHLivePhoto? = await withCheckedContinuation { c in
                var sent = false
                PHLivePhoto.request(withResourceFileURLs: [f.photo, f.video], placeholderImage: nil, targetSize: .zero, contentMode: .aspectFit) { p, info in
                    if (info[PHLivePhotoInfoIsDegradedKey] as? Bool) != true, !sent { sent = true; c.resume(returning: p) }
                }
            }
            note("live photo pair \(live == nil ? "FAILED" : "ok")")
            let key = SymmetricKey(size: .bits256), d = FileManager.default.temporaryDirectory, plain = d.appendingPathComponent("a"), enc = d.appendingPathComponent("b"), back = d.appendingPathComponent("c")
            for n in [0, 1, 2 << 20, (5 << 20) + 7] {
                let data = n == 0 ? Data() : try VaultCrypto.random(n); try data.write(to: plain); try VaultCrypto.encrypt(plain, to: enc, key: key); try VaultCrypto.decrypt(enc, to: back, key: key)
                var bad = try Data(contentsOf: enc); let same = try Data(contentsOf: back) == data; bad[bad.count - 3] ^= 1; try bad.write(to: enc); let caught = (try? VaultCrypto.decrypt(enc, to: back, key: key)) == nil
                note("encryption \(n) bytes \(same && caught ? "ok" : "FAILED")")
            }
            let vault = await VaultStore(), secret = URL.cachesDirectory.appendingPathComponent("secret.txt"), text = Data("سر صغير".utf8); await vault.wipe()
            try text.write(to: secret); try await vault.create("phrase-one"); try await vault.add(file: secret)
            let copy = try await vault.backup(); await vault.wipe()
            let wrong = (try? await vault.restoreBackup(copy, phrase: "nope-nope")) == nil, n = try await vault.restoreBackup(copy, phrase: "phrase-one"), one = try Data(contentsOf: try await vault.preview(await vault.items[0])) == text
            await vault.wipe(); try await vault.create("phrase-two"); let merged = try await vault.restoreBackup(copy, phrase: "phrase-one"), two = try Data(contentsOf: try await vault.preview(await vault.items[0])) == text
            note("vault backup \(wrong && n == 1 && one && merged == 1 && two ? "ok" : "FAILED \(wrong) \(n) \(one) \(merged) \(two)")"); await vault.wipe()
        } catch { note("FAILED \(error)") }
        note("end")
        #endif
    }
}
