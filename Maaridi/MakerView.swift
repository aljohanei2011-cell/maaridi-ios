import AVFoundation
import Photos
import SwiftUI

struct MakerStart: Identifiable { let id = UUID(); let assetID: String; var edit: Wallpaper?; var preview = false }

@MainActor final class MakerModel: ObservableObject {
    @Published var start = 0.0
    @Published var end = 3.0
    @Published var framing = Framing()
    @Published var duration = 0.0
    @Published var now = 0.0
    @Published var playing = false
    @Published var frames: [UIImage] = []
    @Published var video = CGSize(width: 9, height: 16)
    @Published var failed = false
    @Published var viewStart = 0.0
    var span: Double { min(max(0.1, duration), Self.window) }
    private var strip: Task<Void, Never>?
    static let window = 15.0
    let player = AVPlayer()
    var once = false
    private(set) var asset: AVAsset?
    private var observer: Any?
    static let minimum = 1.0, maximum = 5.0

    func load(_ s: MakerStart, clip: Double) async {
        guard let ph = PhotoLibrary.asset(s.assetID), let a = await PhotoLibrary.avAsset(ph), let t = try? await a.loadTracks(withMediaType: .video).first,
              let size = try? await LivePhotoMaker.displaySize(t), let d = try? await a.load(.duration).seconds, d > 0.3 else { failed = true; return }
        asset = a; video = size; duration = d
        if let e = s.edit { start = min(e.start, max(0, d - 0.3)); end = min(e.end, d); framing = e.framing } else { end = min(clip, d) }
        player.isMuted = true; player.actionAtItemEnd = .pause; player.replaceCurrentItem(with: AVPlayerItem(asset: a))
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in MainActor.assumeIsolated { self?.tick(t.seconds) } }
        once = s.preview; restart()
        viewStart = min(max(0, start - 2), max(0, d - span)); drawStrip()
    }
    func drawStrip() {
        guard let a = asset else { return }; strip?.cancel(); let from = viewStart, len = span
        strip = Task {
        try? await Task.sleep(for: .milliseconds(frames.isEmpty ? 0 : 200)); if Task.isCancelled { return }
        let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 160, height: 160); g.requestedTimeToleranceBefore = .positiveInfinity; g.requestedTimeToleranceAfter = .positiveInfinity
        var new: [UIImage] = []
        for await r in g.images(for: (0..<8).map { CMTime(seconds: from + len * (Double($0) + 0.5) / 8, preferredTimescale: 600) }) { if Task.isCancelled { return }; if let c = try? r.image { new.append(UIImage(cgImage: c)) } }
        frames = new
        }
    }
    /// Long videos show 15 seconds at a time; moving through the video takes the clip along.
    func scroll(to v: Double) { let l = end - start, off = start - viewStart; viewStart = min(max(0, v), max(0, duration - span)); start = min(viewStart + off, duration - l); end = start + l; seek(start); drawStrip() }
    private func tick(_ t: Double) {
        now = t
        if playing && t >= end - 0.04 { if once { pause() } else { restart() } }
    }
    func seek(_ t: Double) { player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero); now = t }
    func restart() { seek(start); player.play(); playing = true }
    func pause() { player.pause(); playing = false }
    func stop() { pause(); if let observer { player.removeTimeObserver(observer) }; observer = nil; player.replaceCurrentItem(with: nil) }
    func setStart(_ v: Double) { start = min(max(v, viewStart, max(0, end - Self.maximum)), max(0, end - min(Self.minimum, duration))); seek(start) }
    func setEnd(_ v: Double) { end = max(min(v, min(viewStart + span, start + Self.maximum)), start + min(Self.minimum, duration)); end = min(end, duration); seek(max(start, end - 0.05)) }
    func slide(to v: Double, length: Double) { start = min(max(viewStart, v), max(viewStart, viewStart + span - length)); end = start + length; seek(start) }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    final class V: UIView { override class var layerClass: AnyClass { AVPlayerLayer.self }; var l: AVPlayerLayer { layer as! AVPlayerLayer } }
    func makeUIView(context: Context) -> V { let v = V(); v.l.player = player; v.l.videoGravity = .resize; v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: V, context: Context) {}
}

struct MakerView: View {
    let start: MakerStart
    @StateObject private var m = MakerModel()
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var store: WallpaperStore
    @Environment(\.dismiss) private var dismiss
    @State private var clean = false
    @State private var moving = false
    @State private var base: Framing?
    @State private var grab: Double?
    @State private var progress: Double?
    @State private var done = false
    @State private var poster: UIImage?
    @State private var pop = false
    @State private var error: String?

    var body: some View {
        GeometryReader { g in
            let full = CGSize(width: g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing, height: g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom)
            ZStack {
                stage(full).frame(width: full.width, height: full.height).position(x: g.size.width / 2, y: (g.size.height + g.safeAreaInsets.bottom - g.safeAreaInsets.top) / 2)
                VStack(spacing: 2) {
                    Text(Fmt.long(.now)).font(.title3.weight(.medium)); Text(Fmt.clock(.now)).font(.system(size: 88, weight: .medium, design: .rounded)).kerning(-2); Spacer()
                }
                .foregroundStyle(.white).shadow(color: .black.opacity(0.4), radius: 8).padding(.top, 64).allowsHitTesting(false)
                VStack {
                    if !clean { HStack { GlassIcon(icon: "chevron.backward", label: "رجوع") { dismiss() }.accessibilityIdentifier("maker-close"); Spacer() } }
                    Spacer()
                    if clean { Text("المس الشاشة للرجوع إلى التعديل").font(.subheadline).foregroundStyle(.white).shadow(radius: 4).padding(.bottom, 20) } else { panel }
                }
                .padding(.horizontal, 10)
                if m.duration == 0 && !m.failed { ProgressView().tint(.white).controlSize(.large) }
            }
        }
        .background(.black).environment(\.colorScheme, .dark).statusBarHidden()
        .task { await m.load(start, clip: Double(prefs.clip)); clean = start.preview }
        .onDisappear { m.stop() }
        .fullScreenCover(isPresented: Binding(get: { progress != nil }, set: { if !$0 { progress = nil } })) { resultView }
        .alert("تعذّر فتح الفيديو", isPresented: $m.failed) { Button("رجوع") { dismiss() } } message: { Text("ربما حُذف من صورك، أو لم يكتمل تنزيله من iCloud.") }
        .environment(\.layoutDirection, .rightToLeft).environment(\.locale, Fmt.locale)
    }

    /// The Lock Screen shows the middle of a 9:16 picture at full height, so the canvas here is the same 9:16 area.
    private func canvas(_ full: CGSize) -> CGSize { let w = max(full.width, full.height * 9 / 16); return CGSize(width: w, height: w * 16 / 9) }

    private func stage(_ full: CGSize) -> some View {
        let c = canvas(full), r = m.framing.rect(video: m.video, canvas: c)
        return ZStack {
            Color.black
            PlayerSurface(player: m.player).frame(width: r.width, height: r.height).position(x: r.midX - (c.width - full.width) / 2, y: r.midY - (c.height - full.height) / 2)
        }
        .environment(\.layoutDirection, .leftToRight).frame(width: full.width, height: full.height).clipped().contentShape(Rectangle())
        .onTapGesture { if clean { withAnimation(.snappy) { clean = false }; m.once = false; m.restart() } }
        .gesture(DragGesture(minimumDistance: 4).onChanged { d in
            guard !clean else { return }
            if base == nil { base = m.framing }; let b = base!; let sx = c.width - r.width, sy = c.height - r.height
            if sx < -1 { m.framing.x = min(1, max(0, b.x + d.translation.width / sx)) }
            if sy < -1 { m.framing.y = min(1, max(0, b.y + d.translation.height / sy)) }
            withAnimation(.snappy) { moving = true }
        }.onEnded { _ in settle() })
        .simultaneousGesture(MagnifyGesture().onChanged { z in guard !clean else { return }; if base == nil { base = m.framing }; m.framing.zoom = min(4, max(1, base!.zoom * z.magnification)); withAnimation(.snappy) { moving = true } }.onEnded { _ in settle() })
        .accessibilityLabel("اسحب لتحريك الفيديو وقرّب بإصبعين")
    }
    private func settle() { base = nil; withAnimation(.snappy.delay(0.3)) { moving = false } }

    private var panel: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                Button { if m.playing { m.pause() } else { m.restart() } } label: { Image(systemName: m.playing ? "pause.fill" : "play.fill").font(.title3).foregroundStyle(.black).frame(width: 48, height: 48).background(.white, in: Circle()) }.buttonStyle(.plain).accessibilityLabel(m.playing ? "إيقاف" : "تشغيل")
                VStack(alignment: .leading, spacing: 2) { Text(Fmt.seconds(m.end - m.start)).font(.body.weight(.semibold)); Text("اسحب الخلفية لضبطها").font(.footnote).foregroundStyle(Theme.dim) }
                Spacer()
            }
            if !moving {
                strip.frame(height: 46).padding(.horizontal, 24)
                if m.duration > MakerModel.window + 1 {
                    HStack(spacing: 10) {
                        Text(Fmt.time(m.start)); Slider(value: Binding(get: { m.viewStart }, set: { m.pause(); m.scroll(to: $0) }), in: 0...(m.duration - m.span)) { on in if !on { m.restart() } }.accessibilityLabel("مكان المقطع في الفيديو"); Text(Fmt.time(m.duration))
                    }.font(.footnote).monospacedDigit().environment(\.layoutDirection, .leftToRight)
                }
                HStack(spacing: 10) {
                    Button("معاينة") { withAnimation(.snappy) { clean = true }; m.once = true; m.restart() }.buttonStyle(SoftButton()).frame(width: 110)
                    Button("إنشاء وحفظ") { create() }.buttonStyle(MainButton()).disabled(m.duration == 0).accessibilityIdentifier("create")
                }
            }
        }
        .foregroundStyle(.white).padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous)).overlay { GlassEdge(radius: 30) }.padding(.bottom, 6)
    }

    private var strip: some View {
        GeometryReader { g in
            let w = g.size.width, d = m.span, o = m.viewStart, a = w * (m.start - o) / d, b = w * (m.end - o) / d
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) { ForEach(Array(m.frames.enumerated()), id: \.offset) { _, f in Image(uiImage: f).resizable().scaledToFill().frame(width: w / 8, height: 46).clipped() } }
                    .frame(width: w, height: 46, alignment: .leading).background(.white.opacity(0.1))
                    .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, a)) }
                    .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.6)).frame(width: max(0, w - b)) }
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                RoundedRectangle(cornerRadius: 14).strokeBorder(.white, lineWidth: 3).frame(width: max(1, b - a), height: 50).contentShape(Rectangle()).offset(x: a, y: -2)
                    .gesture(DragGesture(minimumDistance: 1).onChanged { v in if grab == nil { grab = m.start; m.pause() }; m.slide(to: grab! + v.translation.width / w * d, length: m.end - m.start) }.onEnded { _ in grab = nil; m.restart() })
                Rectangle().fill(.tint).frame(width: 2, height: 42).offset(x: w * (min(max(m.now, m.start), m.end) - o) / d, y: 2).allowsHitTesting(false)
                handle(a, -1, m.start, "بداية المقطع", w, d) { m.setStart($0) }
                handle(b, 1, m.end, "نهاية المقطع", w, d) { m.setEnd($0) }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
    }
    private func handle(_ x: CGFloat, _ side: CGFloat, _ value: Double, _ label: String, _ w: CGFloat, _ d: Double, set: @escaping (Double) -> Void) -> some View {
        Capsule().fill(.white).frame(width: 14, height: 30).overlay { Capsule().fill(.black).frame(width: 3, height: 14) }.shadow(radius: 3)
            .offset(x: -side * 15).frame(width: 44, height: 46).contentShape(Rectangle()).offset(x: x - 22 + side * 15)
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { v in if grab == nil { grab = value; m.pause() }; set(grab! + v.translation.width / w * d) }.onEnded { _ in grab = nil; m.restart(); prefs.tap() })
            .accessibilityLabel(label).accessibilityValue(String(format: "%.1f", value)).accessibilityAdjustableAction { set(value + ($0 == .increment ? 0.2 : -0.2)) }
    }

    private func create() {
        guard let asset = m.asset else { return }
        m.pause(); done = false; error = nil; progress = 0
        let s = m.start, e = m.end, f = m.framing, album = prefs.album
        Task {
            do {
                let files = try await LivePhotoMaker.make(asset: asset, start: s, end: e, framing: f) { p in Task { @MainActor in if progress != nil { progress = max(progress ?? 0, p * 0.95) } } }
                let image = UIImage(contentsOfFile: files.photo.path)?.preparingThumbnail(of: CGSize(width: 540, height: 960))
                try await LivePhotoMaker.save(files, album: album)
                var w = start.edit ?? Wallpaper(name: store.nextName, assetID: start.assetID, start: s, end: e, framing: f)
                w.start = s; w.end = e; w.framing = f; w.date = .now
                store.put(w, poster: image); poster = image; pop = false; withAnimation { progress = 1; done = true }; withAnimation(.spring(duration: 0.45, bounce: 0.25)) { pop = true }; prefs.tap()
            } catch { self.error = (error as? LivePhotoMaker.Failure)?.errorDescription ?? error.localizedDescription }
        }
    }

    private var resultView: some View {
        ZStack {
            Sky()
            VStack(spacing: 14) {
                Spacer()
                if done, let poster {
                    Image(uiImage: poster).resizable().scaledToFill().frame(width: 140, height: 272).clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .shadow(color: .black.opacity(0.16), radius: 20, y: 10)
                        .overlay(alignment: .bottomTrailing) { Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(.white).frame(width: 42, height: 42).background(Color(0x2F8A62, 0x2F8A62), in: Circle()).offset(x: 12, y: 12).scaleEffect(pop ? 1 : 0.2) }
                        .scaleEffect(pop ? 1 : 0.9).padding(.bottom, 10).accessibilityLabel("خلفيتك")
                } else {
                    ZStack { Ring(parts: [(progress ?? 0, prefs.accentColor)], width: 16); Text("\(Int((progress ?? 0) * 100))%").font(.system(size: 46, weight: .semibold)).monospacedDigit() }.frame(width: 210, height: 210)
                }
                Text(error != nil ? "لم تكتمل الخلفية" : done ? "حُفظت في صورك" : "نجهّز خلفيتك").font(.title2.weight(.semibold)).accessibilityIdentifier(done ? "saved" : "working")
                if let error { Text(error).foregroundStyle(Theme.dim).multilineTextAlignment(.center) }
                if done {
                    WallpaperSteps()
                }
                Spacer()
                if done { Button("فتح الصور") { UIApplication.shared.open(URL(string: "photos-redirect://")!) }.buttonStyle(MainButton()) }
                if done || error != nil { Button(done ? "تم" : "رجوع") { progress = nil; if done { dismiss() } }.buttonStyle(SoftButton()).accessibilityIdentifier("done") }
            }
            .padding(20)
        }
        .preferredColorScheme(prefs.scheme).environment(\.layoutDirection, .rightToLeft).tint(prefs.accentColor)
    }
}

struct WallpaperSteps: View {
    var body: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                step("1", "افتح تطبيق الصور واختر خلفيتك"); Divider()
                step("2", "اضغط مشاركة، ثم استخدام كخلفية"); Divider()
                step("3", "تأكد أن زر Live Photo مفعّل، ثم اضغط إضافة")
            }.card()
            if ProcessInfo.processInfo.isLowPowerModeEnabled || UIAccessibility.isReduceMotionEnabled { Text(ProcessInfo.processInfo.isLowPowerModeEnabled ? "وضع الطاقة المنخفضة مفعّل، وقد يوقف حركة الخلفية." : "تقليل الحركة مفعّل، وقد يوقف حركة الخلفية.").font(.footnote.bold()).foregroundStyle(Theme.danger) }
            Text("في تطبيق الصور تظهر الحركة سريعة، وشاشة القفل تعرضها أبطأ.").font(.footnote).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
        }
    }
    private func step(_ n: String, _ t: String) -> some View { HStack(spacing: 12) { Text(n).font(.subheadline.bold()).frame(width: 28, height: 28).background(Theme.fill, in: Circle()); Text(t).font(.subheadline); Spacer(minLength: 0) } }
}
