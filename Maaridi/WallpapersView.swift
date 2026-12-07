import Photos
import SwiftUI

struct Wallpaper: Codable, Identifiable, Equatable {
    var id = UUID(); var name: String; var assetID: String; var start: Double; var end: Double; var framing: Framing; var date = Date()
}

@MainActor final class WallpaperStore: ObservableObject {
    @Published private(set) var items: [Wallpaper] = []
    private let dir = URL.applicationSupportDirectory.appendingPathComponent("Wallpapers")
    private var index: URL { dir.appendingPathComponent("index.json") }
    init() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: index), let l = try? JSONDecoder().decode([Wallpaper].self, from: d) { items = l }
    }
    func poster(_ w: Wallpaper) -> URL { dir.appendingPathComponent("\(w.id.uuidString).jpg") }
    var nextName: String { "خلفية \((items.compactMap { Int($0.name.replacingOccurrences(of: "خلفية ", with: "")) }.max() ?? 0) + 1)" }
    func put(_ w: Wallpaper, poster image: UIImage?) {
        if let d = image?.jpegData(compressionQuality: 0.85) { try? d.write(to: poster(w), options: .atomic) }
        if let i = items.firstIndex(where: { $0.id == w.id }) { items[i] = w } else { items.insert(w, at: 0) }
        save()
    }
    func rename(_ w: Wallpaper, _ n: String) { if let i = items.firstIndex(where: { $0.id == w.id }), !n.isEmpty { items[i].name = n; save() } }
    func remove(_ w: Wallpaper) -> () -> Void {
        let i = items.firstIndex(of: w) ?? 0, image = UIImage(contentsOfFile: poster(w).path); items.removeAll { $0.id == w.id }; save(); try? FileManager.default.removeItem(at: poster(w))
        return { [weak self] in guard let self else { return }; if let d = image?.jpegData(compressionQuality: 0.9) { try? d.write(to: self.poster(w)) }; self.items.insert(w, at: min(i, self.items.count)); self.save() }
    }
    private func save() { if let d = try? JSONEncoder().encode(items) { try? d.write(to: index, options: .atomic) } }
}

struct WallpapersView: View {
    @EnvironmentObject private var store: WallpaperStore
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var toast: ToastCenter
    @State private var choosing = false
    @State private var maker: MakerStart?
    @State private var pending: String?
    @State private var renaming: Wallpaper?
    @State private var name = ""
    @State private var help = false

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 14) {
                    PageHeader(title: "خلفياتك") { if photos.ready && !store.items.isEmpty { IconButton(icon: "plus", label: "خلفية جديدة") { choosing = true }.accessibilityIdentifier("new-wallpaper") } }
                    if photos.ready {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10, alignment: .top), GridItem(.flexible(), alignment: .top)], spacing: 16) {
                            if store.items.isEmpty { Button { choosing = true } label: {
                                VStack(spacing: 12) {
                                    Image(systemName: "plus").font(.title2.bold()).foregroundStyle(.white).frame(width: 60, height: 60).background(.tint, in: Circle())
                                    Text("خلفية جديدة").font(.body.weight(.semibold))
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity).aspectRatio(9 / 17.5, contentMode: .fit)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 30, style: .continuous)).overlay { GlassEdge(radius: 30) }
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("new-wallpaper") }
                            ForEach(store.items) { card($0) }
                        }
                    } else { PhotoAccess() }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 110)
            }
        }
        .sheet(isPresented: $choosing, onDismiss: { if let p = pending { pending = nil; maker = MakerStart(assetID: p) } }) { VideoChooser { pending = $0.localIdentifier; choosing = false }.sheetStyle() }
        .sheet(isPresented: $help) { VStack(spacing: 16) { Text("طريقة تعيين الخلفية").font(.title3.weight(.semibold)); WallpaperSteps(); Button("فتح الصور") { UIApplication.shared.open(URL(string: "photos-redirect://")!) }.buttonStyle(MainButton()) }.padding(20).padding(.top, 14).sheetStyle([.medium, .large]) }
        .fullScreenCover(item: $maker) { MakerView(start: $0) }
        .alert("تغيير الاسم", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) { TextField("الاسم", text: $name); Button("حفظ") { if let r = renaming { store.rename(r, name) } }; Button("إلغاء", role: .cancel) {} }
    }

    private func card(_ w: Wallpaper) -> some View {
        Menu {
            Button("معاينة على شاشة القفل", systemImage: "eye") { maker = MakerStart(assetID: w.assetID, edit: w, preview: true) }
            Button("طريقة التعيين", systemImage: "questionmark.circle") { help = true }
            Button("تعديل", systemImage: "slider.horizontal.3") { maker = MakerStart(assetID: w.assetID, edit: w) }
            Button("نسخة جديدة منها", systemImage: "plus.square.on.square") { var c = w; c.id = UUID(); c.name = store.nextName; maker = MakerStart(assetID: w.assetID, edit: c) }
            Button("تغيير الاسم", systemImage: "pencil") { name = w.name; renaming = w }
            Button("حذف من القائمة", systemImage: "trash", role: .destructive) { let u = store.remove(w); toast.show("حُذفت من القائمة، ونسختها في الصور باقية", undo: u) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.aspectRatio(9 / 17.5, contentMode: .fit)
                    .overlay { if let i = UIImage(contentsOfFile: store.poster(w).path) { Image(uiImage: i).resizable().scaledToFill() } else { Theme.fill } }
                    .overlay(alignment: .top) { Text(Fmt.clock(.now)).font(.system(size: 36, weight: .medium)).foregroundStyle(.white).shadow(radius: 4).padding(.top, 26) }
                    .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous)).padding(.bottom, 6)
                Text(w.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).padding(.horizontal, 6)
                Text(Fmt.seconds(w.end - w.start) + "، " + Fmt.day(w.date)).font(.footnote).foregroundStyle(Theme.dim).padding(.horizontal, 6)
            }
        }
        .accessibilityIdentifier("wallpaper")
    }
}

struct VideoChooser: View {
    @EnvironmentObject private var photos: PhotoLibrary
    let pick: (PHAsset) -> Void
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("اختر الفيديو").font(.title3.weight(.semibold)).padding(.top, 24)
                if photos.status == .limited { MoreAccess() }
                let v = photos.videos
                if v.isEmpty { EmptyNote(icon: "video", text: "لا توجد فيديوهات في صورك بعد.") }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(v, id: \.localIdentifier) { a in
                        Button { pick(a) } label: { AssetThumb(asset: a).aspectRatio(0.75, contentMode: .fit).overlay(alignment: .bottomTrailing) { Badge(text: Fmt.time(a.duration)) }.clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                            .buttonStyle(.plain).accessibilityIdentifier("video").accessibilityLabel("فيديو " + Fmt.time(a.duration) + " " + Fmt.day(a.creationDate ?? .now))
                    }
                }
            }
            .padding(18)
        }
    }
}
