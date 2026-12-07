import Photos
import SwiftUI
import Vision

struct SimilarSet: Identifiable { let id: String; let best: PHAsset; let extra: [PHAsset] }

@MainActor final class CleanupModel: ObservableObject {
    @Published var large: [PHAsset] = []
    @Published var similar: [SimilarSet] = []
    @Published var shots: [PHAsset] = []
    @Published var sizes: [String: Int64] = [:]
    @Published var picked: Set<String> = []
    @Published var scanning = true
    private var task: Task<Void, Never>?

    var everything: [PHAsset] { large + similar.flatMap(\.extra) + shots }
    var total: Int64 { everything.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) } }
    var chosen: [PHAsset] { var seen = Set<String>(); return everything.filter { picked.contains($0.localIdentifier) && seen.insert($0.localIdentifier).inserted } }
    var chosenBytes: Int64 { chosen.reduce(0) { $0 + (sizes[$1.localIdentifier] ?? 0) } }

    func scan(_ assets: [PHAsset]) {
        task?.cancel(); scanning = true; picked = []
        task = Task {
            let old = Calendar.current.date(byAdding: .day, value: -90, to: .now)!, free = assets.filter { !$0.isFavorite }
            let v = await Task.detached(priority: .userInitiated) { free.filter { $0.mediaType == .video }.map { ($0, PhotoLibrary.bytes($0)) }.filter { $0.1 > 50_000_000 }.sorted { $0.1 > $1.1 }.prefix(40).map { $0 } }.value
            if Task.isCancelled { return }
            large = v.map(\.0); for x in v { sizes[x.0.localIdentifier] = x.1 }
            let s = await Task.detached(priority: .userInitiated) { free.filter { $0.mediaSubtypes.contains(.photoScreenshot) && ($0.creationDate ?? .now) < old }.prefix(300).map { ($0, PhotoLibrary.bytes($0)) } }.value
            if Task.isCancelled { return }
            shots = s.map(\.0); for x in s { sizes[x.0.localIdentifier] = x.1 }
            let images = Array(assets.lazy.filter { $0.mediaType == .image && !$0.mediaSubtypes.contains(.photoScreenshot) }.prefix(1500))
            for group in Self.bursts(images) {
                if Task.isCancelled { return }
                if let set = await Self.compare(group) { similar.append(set); for a in set.extra { sizes[a.localIdentifier] = PhotoLibrary.bytes(a) } }
            }
            scanning = false
        }
    }
    func stop() { task?.cancel() }
    func keep(_ a: PHAsset, in s: SimilarSet) {
        guard let i = similar.firstIndex(where: { $0.id == s.id }) else { return }
        picked.remove(a.localIdentifier); sizes[s.best.localIdentifier] = PhotoLibrary.bytes(s.best)
        similar[i] = SimilarSet(id: s.id, best: a, extra: (s.best.isFavorite ? [] : [s.best]) + s.extra.filter { $0.localIdentifier != a.localIdentifier })
    }

    /// Photos taken within 20 seconds of each other.
    nonisolated static func bursts(_ l: [PHAsset]) -> [[PHAsset]] {
        var out: [[PHAsset]] = [], run: [PHAsset] = []
        for a in l {
            if let p = run.last?.creationDate, let d = a.creationDate, abs(p.timeIntervalSince(d)) <= 20, run.count < 12 { run.append(a) } else { if run.count > 1 { out.append(run) }; run = [a] }
        }
        if run.count > 1 { out.append(run) }; return out
    }
    /// How crisp the edges are. A blurred or shaky photo scores lower.
    nonisolated static func sharpness(_ c: CGImage) -> Double {
        let n = 160; var px = [UInt8](repeating: 0, count: n * n)
        px.withUnsafeMutableBytes { b in if let x = CGContext(data: b.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) { x.interpolationQuality = .high; x.draw(c, in: CGRect(x: 0, y: 0, width: n, height: n)) } }
        var sum = 0.0; for y in 1..<n - 1 { for x in 1..<n - 1 { let i = y * n + x, v = 4 * Int(px[i]) - Int(px[i - 1]) - Int(px[i + 1]) - Int(px[i - n]) - Int(px[i + n]); sum += Double(v * v) } }; return sum
    }
    /// A 64-bit outline of the picture: is each cell brighter than the one beside it?
    nonisolated static func outline(_ c: CGImage) -> UInt64? {
        var px = [UInt8](repeating: 0, count: 72)
        let ok = px.withUnsafeMutableBytes { b -> Bool in
            guard let x = CGContext(data: b.baseAddress, width: 9, height: 8, bitsPerComponent: 8, bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            x.interpolationQuality = .high; x.draw(c, in: CGRect(x: 0, y: 0, width: 9, height: 8)); return true
        }
        guard ok else { return nil }
        var h: UInt64 = 0; for y in 0..<8 { for x in 0..<8 { h = h << 1 | (px[y * 9 + x] > px[y * 9 + x + 1] ? 1 : 0) } }; return h
    }
    nonisolated static func compare(_ g: [PHAsset]) async -> SimilarSet? {
        var prints: [(PHAsset, VNFeaturePrintObservation, UInt64, Double)] = []
        for a in g {
            guard let c = await PhotoLibrary.thumbnail(a, side: 300)?.cgImage, let h = outline(c) else { continue }
            let r = VNGenerateImageFeaturePrintRequest(); try? VNImageRequestHandler(cgImage: c).perform([r]); if let o = r.results?.first { prints.append((a, o, h, sharpness(c))) }
        }
        guard let first = prints.first else { return nil }
        // Both checks must agree: what the picture shows, and how light and dark are laid out.
        let near = prints.filter { p in var d: Float = 9; try? first.1.computeDistance(&d, to: p.1); return d < 0.35 && (first.2 ^ p.2).nonzeroBitCount <= 10 }
        guard near.count > 1, let best = (near.first { $0.0.isFavorite } ?? near.max { $0.3 < $1.3 })?.0 else { return nil }
        let extra = near.map(\.0).filter { $0.localIdentifier != best.localIdentifier && !$0.isFavorite }
        return extra.isEmpty ? nil : SimilarSet(id: best.localIdentifier, best: best, extra: extra)
    }
}

struct CleanupView: View {
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var toast: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var m = CleanupModel()
    @State private var look: ViewerStart?

    var body: some View {
        ZStack(alignment: .bottom) {
            Sky()
            ScrollView {
                VStack(spacing: 12) {
                    PageHeader(title: "تنظيف المساحة") { IconButton(icon: "xmark", label: "إغلاق") { dismiss() } }
                    if photos.ready {
                        if photos.status == .limited { MoreAccess() }
                        if !m.everything.isEmpty { ZStack {
                            Ring(parts: [(m.total > 0 ? Double(m.chosenBytes) / Double(m.total) : 0, prefs.accentColor)], width: 13).animation(.snappy, value: m.chosenBytes)
                            VStack(spacing: 2) { Text(Fmt.size(m.chosenBytes)).font(.system(size: 27, weight: .semibold)); Text("من \(Fmt.size(m.total))").font(.footnote).foregroundStyle(Theme.dim) }
                        }.frame(width: 166, height: 166) }
                        if m.scanning { HStack(spacing: 10) { ProgressView(); Text("نفحص صورك على جوالك").font(.subheadline).foregroundStyle(Theme.dim) } }
                        if !m.large.isEmpty { group("فيديوهات كبيرة", "راجعها قبل الحذف", m.large) { tile($0, 190) } }
                        if !m.similar.isEmpty { similarGroup }
                        if !m.shots.isEmpty { group("لقطات شاشة", "أقدم من ثلاثة أشهر", m.shots) { tile($0, 92) } }
                        if !m.scanning && m.everything.isEmpty { VStack(spacing: 12) { Image(systemName: "checkmark.circle.fill").font(.system(size: 60)).foregroundStyle(Theme.file); Text("لا يوجد شيء للتنظيف").font(.headline) }.padding(.vertical, 90) }
                    } else { PhotoAccess() }
                }.padding(16).padding(.bottom, 90)
            }
            if photos.ready && !m.everything.isEmpty { Button(m.chosen.isEmpty ? "اختر ما تريد حذفه" : "حذف \(Fmt.size(m.chosenBytes))") { remove() }.buttonStyle(MainButton()).disabled(m.chosen.isEmpty).padding(16) }
        }
        .fullScreenCover(item: $look) { l in
            ZStack(alignment: .topLeading) { Color.black.ignoresSafeArea(); AssetPage(asset: l.assets[0], active: true) {}; GlassIcon(icon: "xmark", label: "إغلاق") { look = nil }.padding(14).accessibilityIdentifier("look-close") }.environment(\.layoutDirection, .rightToLeft)
        }
        .onAppear { if photos.ready && m.scanning && m.everything.isEmpty { m.scan(photos.assets) } }.onChange(of: photos.assets.isEmpty) { _, e in if !e { m.scan(photos.assets) } }.onChange(of: photos.ready) { _, r in if r { m.scan(photos.assets) } }.onDisappear { m.stop() }
        .tint(prefs.accentColor).environment(\.layoutDirection, .rightToLeft)
    }
    private func remove() {
        let list = m.chosen, b = m.chosenBytes, gone = Set(list.map(\.localIdentifier))
        Task { if await photos.delete(list) {
            m.large.removeAll { gone.contains($0.localIdentifier) }; m.shots.removeAll { gone.contains($0.localIdentifier) }
            m.similar = m.similar.compactMap { s in let e = s.extra.filter { !gone.contains($0.localIdentifier) }; return e.isEmpty ? nil : SimilarSet(id: s.id, best: s.best, extra: e) }
            m.picked = []; dismiss(); toast.show("نُقل \(Fmt.size(b)) إلى المحذوفة مؤخرًا في الصور")
        } }
    }
    private func toggleAll(_ l: [PHAsset]) { let ids = Set(l.map(\.localIdentifier)); if ids.isSubset(of: m.picked) { m.picked.subtract(ids) } else { m.picked.formUnion(ids) } }
    private func head(_ t: String, _ s: String, _ l: [PHAsset]) -> some View {
        HStack { VStack(alignment: .leading, spacing: 2) { Text(t).font(.headline); Text(s).font(.footnote).foregroundStyle(Theme.dim) }; Spacer()
            Button(Set(l.map(\.localIdentifier)).isSubset(of: m.picked) ? "إلغاء الكل" : "تحديد الكل") { toggleAll(l) }.font(.subheadline.bold()).frame(minHeight: 44) }.padding(.horizontal, 16)
    }
    private func group<C: View>(_ t: String, _ s: String, _ l: [PHAsset], @ViewBuilder _ c: @escaping (PHAsset) -> C) -> some View {
        VStack(spacing: 8) { head(t, s, l); ScrollView(.horizontal) { LazyHStack(spacing: 8) { ForEach(l, id: \.localIdentifier) { c($0) } }.padding(.horizontal, 16) }.scrollIndicators(.hidden).frame(height: 122) }.padding(.vertical, 14).card(0)
    }
    private var similarGroup: some View {
        VStack(spacing: 8) {
            head("صور متشابهة", "نقترح إبقاء الأوضح. اضغط مطولًا على صورة لإبقائها بدلها", m.similar.flatMap(\.extra))
            ScrollView(.horizontal) { LazyHStack(spacing: 18) { ForEach(m.similar) { s in HStack(spacing: 6) {
                AssetThumb(asset: s.best).frame(width: 92, height: 122).onTapGesture { look = ViewerStart(id: s.best.localIdentifier, assets: [s.best]) }.overlay(alignment: .bottomTrailing) { Badge(text: "تبقى") }.clipShape(RoundedRectangle(cornerRadius: 18)); ForEach(s.extra, id: \.localIdentifier) { a in tile(a, 92).contextMenu { Button("إبقاء هذه", systemImage: "checkmark") { m.keep(a, in: s) } } }
            } } }.padding(.horizontal, 16) }.scrollIndicators(.hidden).frame(height: 122)
        }.padding(.vertical, 14).card(0)
    }
    private func tile(_ a: PHAsset, _ w: CGFloat) -> some View {
        let on = m.picked.contains(a.localIdentifier)
        return Button { look = ViewerStart(id: a.localIdentifier, assets: [a]) } label: {
            AssetThumb(asset: a).frame(width: w, height: 122).overlay(alignment: .bottomLeading) { Badge(text: Fmt.size(m.sizes[a.localIdentifier] ?? 0)) }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)).overlay { if on { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.tint, lineWidth: 3) } }
        }.buttonStyle(.plain).accessibilityLabel("عرض، " + Fmt.day(a.creationDate ?? .now)).accessibilityIdentifier("cleanup-look")
        .overlay(alignment: .topTrailing) {
            Button { if on { m.picked.remove(a.localIdentifier) } else { m.picked.insert(a.localIdentifier) }; prefs.tap() } label: { CheckMark(on: on).frame(width: 46, height: 46).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("تحديد للحذف").accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}
