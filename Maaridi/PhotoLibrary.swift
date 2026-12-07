import Photos
import SwiftUI

enum PhotoFilter: Hashable { case all, video, favorite }

struct PhotoRow: Identifiable { let id: String; let assets: [PHAsset]; let wide: Int?; let height: CGFloat }
struct PhotoSection: Identifiable { let id: String; let rows: [PhotoRow] }

@MainActor final class PhotoLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: [PHAsset] = []
    private var registered = false

    var ready: Bool { status == .authorized || status == .limited }
    var photoCount: Int { assets.lazy.filter { $0.mediaType == .image }.count }
    var videos: [PHAsset] { assets.filter { $0.mediaType == .video } }

    override init() { super.init(); if ready { start() } }

    func request() async {
        status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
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
        let r = PHAsset.fetchAssets(with: o)
        assets = r.objects(at: IndexSet(integersIn: 0..<r.count))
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
        do { try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(list as NSArray) }; return true } catch { return false }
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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(r.originalFilename); try await write(r, to: url); return url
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
