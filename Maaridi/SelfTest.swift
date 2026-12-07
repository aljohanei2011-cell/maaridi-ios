import AVFoundation
import CryptoKit
import Photos
import UIKit

/// Runs only with the -selftest launch argument in debug builds: makes a real Live Photo and round-trips the encryption.
enum SelfTest {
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
        } catch { note("FAILED \(error)") }
        note("end")
        #endif
    }
}
