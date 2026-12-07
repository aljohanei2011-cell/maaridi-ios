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
    @State private var share: ShareItem?
    @State private var busy = false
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
                        if let d = a.creationDate { Text(Fmt.day(d)).font(.subheadline.weight(.semibold)).foregroundStyle(.white).padding(.horizontal, 16).frame(height: 46).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16)).environment(\.colorScheme, .dark) }
                    }
                    Spacer()
                    VStack(spacing: 10) {
                        if a.mediaType == .video { Button("استخدام كخلفية") { wallpaper(a) }.font(.body.weight(.semibold)).foregroundStyle(.black).frame(width: 230, height: 50).background(.white, in: RoundedRectangle(cornerRadius: 18)) }
                        HStack(spacing: 10) {
                            GlassIcon(icon: "square.and.arrow.up", label: "مشاركة") { busy = true; Task { if let u = try? await PhotoLibrary.exportForSharing(a) { share = ShareItem(url: u) }; busy = false } }
                            GlassIcon(icon: liked(a) ? "heart.fill" : "heart", label: "مفضلة") { let on = !liked(a); favorites[a.localIdentifier] = on; Task { await photos.toggleFavorite([a], on: on) } }
                            GlassIcon(icon: "lock", label: "نقل إلى الخزنة") { hide(a) }
                            GlassIcon(icon: "trash", label: "حذف", color: Color(uiColor: UIColor(hex: 0xFFB0A4))) { Task { if await photos.delete([a]) { dismiss() } } }
                        }
                    }
                    .padding(.bottom, a.mediaType == .video ? 70 : 8)
                }
                .padding(.horizontal, 14)
            }
            if busy { ProgressView().tint(.white).controlSize(.large) }
        }
        .statusBarHidden(!chrome)
        .sheet(item: $share, onDismiss: { share = nil }) { ActivityView(url: $0.url) }
    }
}

struct ShareItem: Identifiable { let id = UUID(); let url: URL }
struct ActivityView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ c: UIActivityViewController, context: Context) {}
}

struct AssetPage: View {
    let asset: PHAsset, active: Bool
    let tap: () -> Void
    var body: some View {
        if asset.mediaType == .video { VideoPage(asset: asset, active: active) }
        else if asset.mediaSubtypes.contains(.photoLive) { LivePage(asset: asset).onTapGesture(perform: tap) }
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
    let asset: PHAsset
    func makeUIView(context: Context) -> PHLivePhotoView {
        let v = PHLivePhotoView(); v.contentMode = .scaleAspectFit
        let o = PHLivePhotoRequestOptions(); o.isNetworkAccessAllowed = true
        PHImageManager.default().requestLivePhoto(for: asset, targetSize: CGSize(width: 1600, height: 2400), contentMode: .aspectFit, options: o) { p, _ in if let p { v.livePhoto = p; v.startPlayback(with: .hint) } }
        return v
    }
    func updateUIView(_ v: PHLivePhotoView, context: Context) {}
}

struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    var tap: () -> Void = {}
    final class Scroll: UIScrollView, UIScrollViewDelegate {
        let iv = UIImageView(); var tap: () -> Void = {}
        override init(frame: CGRect) {
            super.init(frame: frame); delegate = self; maximumZoomScale = 5; showsVerticalScrollIndicator = false; showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never; backgroundColor = .clear; iv.contentMode = .scaleAspectFit; addSubview(iv)
            let two = UITapGestureRecognizer(target: self, action: #selector(double(_:))); two.numberOfTapsRequired = 2; addGestureRecognizer(two)
            let one = UITapGestureRecognizer(target: self, action: #selector(single)); one.require(toFail: two); addGestureRecognizer(one)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() { super.layoutSubviews(); if zoomScale == 1, iv.frame.size != bounds.size { iv.frame = CGRect(origin: .zero, size: bounds.size); contentSize = bounds.size } }
        func viewForZooming(in s: UIScrollView) -> UIView? { iv }
        @objc func single() { tap() }
        @objc func double(_ g: UITapGestureRecognizer) {
            if zoomScale > 1 { setZoomScale(1, animated: true) } else { let p = g.location(in: iv), w = bounds.width / 2.5, h = bounds.height / 2.5; zoom(to: CGRect(x: p.x - w / 2, y: p.y - h / 2, width: w, height: h), animated: true) }
        }
    }
    func makeUIView(context: Context) -> Scroll { Scroll() }
    func updateUIView(_ v: Scroll, context: Context) { v.iv.image = image; v.tap = tap }
}
