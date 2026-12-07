import AVKit
import Photos
import PhotosUI
import SwiftUI

struct PhotoViewer: View {
    let assets: [PHAsset]
    @State var current: String?
    let wallpaper: (PHAsset) -> Void
    let hide: (PHAsset) -> Void
    @EnvironmentObject private var photos: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var sharing: [PHAsset]?
    @State private var chrome = true
    @State private var favorites: [String: Bool] = [:]

    init(assets: [PHAsset], current: String, wallpaper: @escaping (PHAsset) -> Void, hide: @escaping (PHAsset) -> Void) {
        self.assets = assets; _current = State(initialValue: current); self.wallpaper = wallpaper; self.hide = hide
    }
    private var asset: PHAsset? { assets.first { $0.localIdentifier == current } }
    private func liked(_ a: PHAsset) -> Bool { favorites[a.localIdentifier] ?? a.isFavorite }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if chrome, let a = asset { GeometryReader { g in AssetThumb(asset: a, pixels: 200).frame(width: g.size.width, height: g.size.height).blur(radius: 40).opacity(0.45) }.id(a.localIdentifier).ignoresSafeArea().transition(.opacity) }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(assets, id: \.localIdentifier) { a in
                        AssetPage(asset: a, active: a.localIdentifier == current) { withAnimation { chrome.toggle() } }.containerRelativeFrame([.horizontal, .vertical])
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging).scrollPosition(id: $current).scrollIndicators(.hidden).ignoresSafeArea()
            if chrome, let a = asset {
                VStack {
                    HStack {
                        GlassIcon(icon: "chevron.backward", label: "رجوع") { dismiss() }.accessibilityIdentifier("viewer-close"); Spacer()
                        if let d = a.creationDate { Text(Fmt.full(d)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 50).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18)).overlay { GlassEdge(radius: 18) }.environment(\.colorScheme, .dark) }
                    }
                    Spacer()
                    VStack(spacing: 10) {
                        if a.mediaType == .video { Button("استخدام كخلفية") { wallpaper(a) }.font(.body.weight(.semibold)).foregroundStyle(.black).frame(width: 230, height: 50).background(.white, in: RoundedRectangle(cornerRadius: 18)) }
                        HStack(spacing: 6) {
                            BarIcon(icon: "square.and.arrow.up", label: "مشاركة") { sharing = [a] }
                            BarIcon(icon: liked(a) ? "heart.fill" : "heart", label: "مفضلة") { let on = !liked(a); favorites[a.localIdentifier] = on; Task { await photos.toggleFavorite([a], on: on) } }
                            BarIcon(icon: "lock", label: "نقل إلى الخزنة") { hide(a) }
                            BarIcon(icon: "trash", label: "حذف", color: Color(uiColor: UIColor(hex: 0xFFB0A4))) { Task { if await photos.delete([a]) { dismiss() } } }
                        }
                        .padding(.horizontal, 10).frame(height: 60).background(.ultraThinMaterial, in: Capsule()).overlay { GlassEdge(radius: 30) }.environment(\.colorScheme, .dark)
                    }
                    .padding(.bottom, a.mediaType == .video ? 70 : 8)
                }
                .padding(.horizontal, 14)
            }
        }
        .statusBarHidden(!chrome)
        .modifier(ShareFlow(assets: $sharing))
    }
}

struct BarIcon: View {
    let icon: String, label: String
    var color = Color.white
    let action: () -> Void
    var body: some View { Button(action: action) { Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(width: 56, height: 50).foregroundStyle(color).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(label) }
}

struct ShareItem: Identifiable { let id = UUID(); let urls: [URL] }
struct ActivityView: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: urls, applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct AssetPage: View {
    let asset: PHAsset, active: Bool
    let tap: () -> Void
    var body: some View {
        if asset.mediaType == .video { VideoPage(asset: asset, active: active) }
        else if asset.mediaSubtypes.contains(.photoLive) { LivePage(asset: asset, tap: tap) }
        else { ImagePage(asset: asset, tap: tap) }
    }
}

private struct ImagePage: View {
    let asset: PHAsset; let tap: () -> Void
    @State private var image: UIImage?
    var body: some View {
        ZStack { Color.clear; if let image { ZoomImage(image: image, tap: tap) } else { ProgressView().tint(.white) } }
            .onAppear {
                let o = PHImageRequestOptions(); o.deliveryMode = .opportunistic; o.isNetworkAccessAllowed = true
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 2600, height: 2600), contentMode: .aspectFit, options: o) { i, _ in if let i { DispatchQueue.main.async { image = i } } }
            }
            .onDisappear { image = nil }
    }
}

private struct VideoPage: View {
    let asset: PHAsset, active: Bool
    @EnvironmentObject private var prefs: Prefs
    @State private var player: AVPlayer?
    var body: some View {
        ZStack { if let player { VideoPlayer(player: player) } else { AssetThumb(asset: asset, pixels: 900).aspectRatio(CGFloat(asset.pixelWidth) / CGFloat(max(1, asset.pixelHeight)), contentMode: .fit) } }
            .task(id: active) {
                guard active else { player?.pause(); player = nil; return }
                if let v = await PhotoLibrary.avAsset(asset), !Task.isCancelled { let p = AVPlayer(playerItem: AVPlayerItem(asset: v)); player = p; if prefs.autoplay { p.isMuted = true; p.play() } }
            }
            .onDisappear { player?.pause() }
    }
}

private struct LivePage: UIViewRepresentable {
    let asset: PHAsset; let tap: () -> Void
    func makeUIView(context: Context) -> ZoomScroll {
        let v = PHLivePhotoView(), s = ZoomScroll(v); v.contentMode = .scaleAspectFit
        let o = PHLivePhotoRequestOptions(); o.isNetworkAccessAllowed = true
        PHImageManager.default().requestLivePhoto(for: asset, targetSize: CGSize(width: 1600, height: 2400), contentMode: .aspectFit, options: o) { p, _ in if let p { v.livePhoto = p; if !UIAccessibility.isReduceMotionEnabled { v.startPlayback(with: .hint) } } }
        return s
    }
    func updateUIView(_ v: ZoomScroll, context: Context) { v.tap = tap }
}

/// Pinch or double tap to zoom whatever it holds.
final class ZoomScroll: UIScrollView, UIScrollViewDelegate {
    let inner: UIView; var tap: () -> Void = {}
    init(_ v: UIView) {
        inner = v; super.init(frame: .zero); delegate = self; maximumZoomScale = 5; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never; backgroundColor = .clear; addSubview(v)
        let two = UITapGestureRecognizer(target: self, action: #selector(double(_:))); two.numberOfTapsRequired = 2; addGestureRecognizer(two)
        let one = UITapGestureRecognizer(target: self, action: #selector(single)); one.require(toFail: two); addGestureRecognizer(one)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); if zoomScale == 1, inner.frame.size != bounds.size { inner.frame = CGRect(origin: .zero, size: bounds.size); contentSize = bounds.size } }
    func viewForZooming(in s: UIScrollView) -> UIView? { inner }
    @objc private func single() { tap() }
    @objc private func double(_ g: UITapGestureRecognizer) {
        if zoomScale > 1 { setZoomScale(1, animated: true) } else { let p = g.location(in: inner), w = bounds.width / 2.5, h = bounds.height / 2.5; zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true) }
    }
}

struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    var tap: () -> Void = {}
    func makeUIView(context: Context) -> ZoomScroll { let v = UIImageView(); v.contentMode = .scaleAspectFit; return ZoomScroll(v) }
    func updateUIView(_ v: ZoomScroll, context: Context) { (v.inner as? UIImageView)?.image = image; v.tap = tap }
}
