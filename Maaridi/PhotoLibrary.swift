import AVFoundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum PhotoFilter: Hashable { case all, video, favorite }

struct PhotoRow: Identifiable { let id: String; let assets: [PHAsset]; let wide: Int?; let height: CGFloat }
struct PhotoSection: Identifiable { let id: String; let rows: [PhotoRow] }

@MainActor final class PhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: [PHAsset] = []
    private var registered = false
    private var turn = 0

    var ready: Bool { status == .authorized || status == .limited }
    var photoCount: Int { assets.lazy.filter { $0.mediaType == .image }.count }
    var videos: [PHAsset] { assets.filter { $0.mediaType == .video } }

    override init() { super.init(); Self.clearShares(); if ready { start() } }

    func request() async {
        status = await SystemPrompt.during { await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        if ready { start() }
    }

    private func start() {
        if !registered { registered = true; PHPhotoLibrary.shared().register(self) }
        reload()
    }

    func reload() {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        turn += 1; let mine = turn
        Task {
            let l = await Task.detached(priority: .userInitiated) { let r = PHAsset.fetchAssets(with: o); return r.objects(at: IndexSet(integersIn: 0..<r.count)) }.value
            if mine == turn { assets = l }
        }
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) { Task { @MainActor in self.reload() } }

    func filtered(_ f: PhotoFilter, _ range: ClosedRange<Date>?) -> [PHAsset] {
        assets.filter { a in
            (f == .all || (f == .video ? a.mediaType == .video : a.isFavorite)) && (range == nil || a.creationDate.map { range!.contains($0) } == true)
        }
    }

    static func sections(_ list: [PHAsset], columns: Int, width: CGFloat) -> [PhotoSection] {
        let cal = Fmt.calendar, today = cal.startOfDay(for: .now), week = cal.date(byAdding: .day, value: -6, to: today)!
        var names: [String] = [], groups: [String: [PHAsset]] = [:]
        for a in list {
            let d = a.creationDate ?? .distantPast
            let n = d >= today ? "اليوم" : d >= week ? "هذا الأسبوع" : Fmt.month(d)
            if groups[n] == nil { names.append(n); groups[n] = [] }
            groups[n]!.append(a)
        }
        let ratio: [CGFloat] = [0, 0.64, 0.59, 0.46, 0.35, 0.28]
        return names.map { n in
            let g = groups[n]!; var rows: [PhotoRow] = [], p = 0, q = 0
            while p < g.count {
                let left = g.count - p
                var c = min(max(1, columns - (q % 2 == 0 ? 1 : 0)), left)
                if left - c == 1 && c < columns { c += 1 }
                let part = Array(g[p..<p + c])
                rows.append(PhotoRow(id: part[0].localIdentifier, assets: part, wide: c > 1 && c < 4 ? (q % 2 == 0 ? 0 : c - 1) : nil, height: width * ratio[min(c, 5)]))
                p += c; q += 1
            }
            return PhotoSection(id: n, rows: rows)
        }
    }

    func toggleFavorite(_ list: [PHAsset], on: Bool) async {
        try? await PHPhotoLibrary.shared().performChanges { for a in list { PHAssetChangeRequest(for: a).isFavorite = on } }
    }

    /// iOS shows its own confirmation, and the items go to Recently Deleted.
    @discardableResult func delete(_ list: [PHAsset]) async -> Bool {
        await SystemPrompt.during { do { try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(list as NSArray) }; return true } catch { return false } }
    }

    nonisolated static func asset(_ id: String) -> PHAsset? { PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject }

    nonisolated static func bytes(_ a: PHAsset) -> Int64 {
        PHAssetResource.assetResources(for: a).reduce(0) { sum, r in
            guard r.responds(to: NSSelectorFromString("fileSize")), let n = r.value(forKey: "fileSize") as? NSNumber else { return sum }
            return sum + n.int64Value
        }
    }

    nonisolated static func write(_ r: PHAssetResource, to url: URL) async throws {
        let o = PHAssetResourceRequestOptions(); o.isNetworkAccessAllowed = true
        try await PHAssetResourceManager.default().writeData(for: r, toFile: url, options: o)
    }

    nonisolated static func exportForSharing(_ a: PHAsset) async throws -> URL {
        let all = PHAssetResource.assetResources(for: a)
        let want: [PHAssetResourceType] = a.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let r = want.lazy.compactMap({ t in all.first { $0.type == t } }).first else { throw CocoaError(.fileNoSuchFile) }
        let dir = shares.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(r.originalFilename); try await write(r, to: url); return url
    }

    nonisolated static let shares = FileManager.default.temporaryDirectory.appendingPathComponent("Share")
    nonisolated static func clearShares() { try? FileManager.default.removeItem(at: shares) }

    /// Copies for sharing. With clean on, photos are redrawn without any metadata and videos lose their location.
    nonisolated static func share(_ list: [PHAsset], clean: Bool) async throws -> [URL] {
        clearShares(); var out: [URL] = []
        for a in list {
            let u = try await exportForSharing(a); guard clean else { out.append(u); continue }
            if a.mediaType == .video {
                let d = u.deletingPathExtension().appendingPathExtension("clean.mov")
                guard let e = AVAssetExportSession(asset: AVURLAsset(url: u), presetName: AVAssetExportPresetPassthrough) else { throw CocoaError(.fileWriteUnknown) }
                e.metadataItemFilter = .forSharing(); try await e.export(to: d, as: .mov); out.append(d)
            } else {
                let d = u.deletingPathExtension().appendingPathExtension("clean.jpg")
                let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: max(a.pixelWidth, a.pixelHeight)]
                guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let c = CGImageSourceCreateThumbnailAtIndex(s, 0, o as CFDictionary), let w = CGImageDestinationCreateWithURL(d as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw CocoaError(.fileReadCorruptFile) }
                CGImageDestinationAddImage(w, c, [kCGImageDestinationLossyCompressionQuality: 0.93] as CFDictionary); guard CGImageDestinationFinalize(w) else { throw CocoaError(.fileWriteUnknown) }; out.append(d)
            }
            try? FileManager.default.removeItem(at: u)
        }
        return out
    }

    nonisolated static func avAsset(_ a: PHAsset) async -> AVAsset? {
        let o = PHVideoRequestOptions(); o.isNetworkAccessAllowed = true; o.deliveryMode = .highQualityFormat; o.version = .current
        return await withCheckedContinuation { c in PHImageManager.default().requestAVAsset(forVideo: a, options: o) { v, _, _ in c.resume(returning: v) } }
    }

    nonisolated static func thumbnail(_ a: PHAsset, side: CGFloat, network: Bool = false) async -> UIImage? {
        let o = PHImageRequestOptions(); o.deliveryMode = .highQualityFormat; o.resizeMode = .fast; o.isNetworkAccessAllowed = network
        return await withCheckedContinuation { c in
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: o) { i, _ in c.resume(returning: i) }
        }
    }
}

struct AssetThumb: View {
    let asset: PHAsset
    var pixels: CGFloat = 500
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    var body: some View {
        Color.clear.overlay {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.fill }
        }
        .clipped().contentShape(Rectangle())
        .onAppear {
            guard image == nil else { return }
            let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.resizeMode = .fast; o.isNetworkAccessAllowed = true
            request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: pixels, height: pixels), contentMode: .aspectFill, options: o) { i, _ in
                if let i { DispatchQueue.main.async { image = i } }
            }
        }
        .onDisappear { if let request { PHImageManager.default().cancelImageRequest(request) }; image = nil; request = nil }
    }
}

struct Badge: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 4).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 9)).padding(7) }
}

struct CheckMark: View {
    let on: Bool
    var body: some View {
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 24)).symbolRenderingMode(.palette)
            .foregroundStyle(.white, on ? AnyShapeStyle(.tint) : AnyShapeStyle(.white)).shadow(radius: 3).padding(8)
    }
}

struct PhotoAccess: View {
    @EnvironmentObject private var photos: PhotoLibrary
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40)).foregroundStyle(Theme.photo)
            Text("اسمح لمعرضي بعرض صورك").font(.headline)
            Text("تبقى صورك على جوالك، ولا يرسلها التطبيق إلى أي مكان.").font(.subheadline).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            Button(photos.status == .notDetermined ? "السماح" : "فتح إعدادات الآيفون") {
                if photos.status == .notDetermined { Task { await photos.request() } } else { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
            }
            .buttonStyle(MainButton())
        }
        .frame(maxWidth: .infinity).card(22)
    }
}

/// Asks once whether location and other photo details should go along, then opens the share sheet.
struct ShareFlow: ViewModifier {
    @Binding var assets: [PHAsset]?
    @State private var item: ShareItem?
    @State private var busy = false
    @State private var failed = false
    func body(content: Content) -> some View {
        content
            .confirmationDialog("مشاركة", isPresented: Binding(get: { assets != nil && !busy }, set: { if !$0 && !busy { assets = nil } }), titleVisibility: .visible) {
                Button("بدون الموقع") { go(true) }; Button("كما هي") { go(false) }; Button("إلغاء", role: .cancel) { assets = nil }
            } message: { Text("الصور تحمل عادة مكان التقاطها.") }
            .overlay { if busy { ProgressView().controlSize(.large).padding(26).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)) } }
            .sheet(item: $item) { ActivityView(urls: $0.urls) }
            .alert("تعذّرت المشاركة", isPresented: $failed) { Button("حسنًا") {} } message: { Text("تحقق من الاتصال إذا كانت الصورة في iCloud.") }
    }
    private func go(_ clean: Bool) {
        guard let l = assets else { return }; busy = true
        Task { do { item = ShareItem(urls: try await PhotoLibrary.share(l, clean: clean)) } catch { failed = true }; assets = nil; busy = false }
    }
}

struct MoreAccess: View {
    var body: some View {
        HStack { Text("معرضي يرى الصور التي اخترتها فقط").font(.subheadline); Spacer()
            Button("اختيار المزيد") {
                guard var top = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow?.rootViewController }).first else { return }
                while let p = top.presentedViewController { top = p }
                PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: top)
            }.font(.subheadline.bold()).frame(minHeight: 44) }.padding(.horizontal, 14).card(2, radius: 18)
    }
}
