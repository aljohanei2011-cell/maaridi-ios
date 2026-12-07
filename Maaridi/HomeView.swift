import Photos
import SwiftUI

struct HomeView: View {
    @Binding var tab: AppTab
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var files: FileStore
    @Environment(\.colorScheme) private var scheme
    @Namespace private var ns
    @State private var disk: (used: Int64, total: Int64) = (0, 1)
    @State private var settings = false
    @State private var cleanup = false
    @State private var viewer: ViewerStart?
    @State private var maker: MakerStart?
    @State private var toVault: VaultIntake?

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        IconButton(icon: "slider.horizontal.3", label: "الإعدادات") { settings = true }.accessibilityIdentifier("settings"); Spacer(); Text("معرضي").font(.title3.weight(.semibold)); Spacer()
                        IconButton(icon: "circle.lefthalf.filled", label: "تبديل الوضع الفاتح والداكن") { prefs.theme = scheme == .dark ? "light" : "dark" }.accessibilityIdentifier("theme")
                    }
                    storage
                    if photos.ready {
                        HStack { Text("الأحدث").font(.headline); Spacer(); Button("عرض الكل") { tab = .photos }.font(.subheadline).foregroundStyle(Theme.dim).frame(minHeight: 44) }.padding(.horizontal, 4).padding(.bottom, -10)
                        recent
                    } else { PhotoAccess() }
                    HStack(spacing: 8) { quick("خلفية حية", "platter.filled.bottom.iphone") { tab = .walls }; quick("تنظيف", "sparkles") { cleanup = true }; quick("الملفات", "folder") { tab = .files } }
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 110)
            }
        }
        .onAppear(perform: measure)
        .sheet(isPresented: $settings) { SettingsView().sheetStyle([.large]) }
        .fullScreenCover(isPresented: $cleanup, onDismiss: measure) { CleanupView() }
        .fullScreenCover(item: $viewer) { v in
            PhotoViewer(assets: v.assets, current: v.id) { a in viewer = nil; after { maker = MakerStart(assetID: a.localIdentifier) } } hide: { a in viewer = nil; after { toVault = VaultIntake(assets: [a]) } }.navigationTransition(.zoom(sourceID: v.id, in: ns))
        }
        .fullScreenCover(item: $maker) { MakerView(start: $0) }
        .sheet(item: $toVault) { VaultIntakeView(intake: $0).sheetStyle([.medium, .large]) }
    }
    private func after(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: f) }
    private func measure() {
        if let v = try? URL.homeDirectory.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]), let t = v.volumeTotalCapacity, let a = v.volumeAvailableCapacityForImportantUsage { disk = (max(0, Int64(t) - a), Int64(t)) }
    }
    private var storage: some View {
        VStack(spacing: 14) {
            HStack(spacing: 16) {
                ZStack {
                    Ring(parts: [(Double(disk.used) / Double(max(1, disk.total)), Theme.photo)], width: 10)
                    VStack(spacing: 0) { Text("\(disk.used / 1_000_000_000)").font(.system(size: 32, weight: .semibold)); Text("من \(disk.total / 1_000_000_000) غ.ب").font(.system(size: 12)).foregroundStyle(Theme.dim) }
                }.frame(width: 122, height: 122)
                VStack(spacing: 0) {
                    line(Theme.photo, "صور", photos.ready ? "\(photos.photoCount)" : "—"); Divider(); line(Theme.video, "فيديو", photos.ready ? "\(photos.videos.count)" : "—"); Divider(); line(Theme.file, "ملفات", "\(files.count)")
                }
            }
            Button { cleanup = true } label: { Label("تنظيف المساحة", systemImage: "sparkles") }.buttonStyle(SoftButton()).accessibilityIdentifier("cleanup")
        }.card()
    }
    private func line(_ c: Color, _ t: String, _ v: String) -> some View { HStack(spacing: 9) { Circle().fill(c).frame(width: 10); Text(t); Spacer(); Text(v).fontWeight(.semibold) }.frame(height: 42) }
    private var recent: some View {
        let list = Array(photos.assets.prefix(12))
        return ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(list, id: \.localIdentifier) { a in
                    Button { viewer = ViewerStart(id: a.localIdentifier, assets: list) } label: { AssetThumb(asset: a, pixels: 900).frame(width: 224, height: 290).overlay(alignment: .bottomTrailing) { if a.mediaType == .video { Badge(text: Fmt.time(a.duration)) } }.clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)) }
                        .buttonStyle(.plain).matchedTransitionSource(id: a.localIdentifier, in: ns)
                }
            }.scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned).scrollIndicators(.hidden).contentMargins(.horizontal, 16, for: .scrollContent).padding(.horizontal, -16).frame(height: 290)
        .overlay { if list.isEmpty { EmptyNote(icon: "photo", text: "لا توجد صور بعد.") } }
    }
    private func quick(_ t: String, _ i: String, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { VStack(spacing: 8) { Image(systemName: i).font(.system(size: 20, weight: .medium)).frame(height: 24); Text(t).font(.system(size: 14, weight: .medium)) }.frame(maxWidth: .infinity).frame(height: 84).card(0, radius: 20) }.buttonStyle(.plain)
    }
}

struct SettingsView: View {
    @EnvironmentObject private var prefs: Prefs
    @Environment(\.dismiss) private var dismiss
    @State private var notices = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: "الإعدادات") { IconButton(icon: "xmark", label: "إغلاق") { dismiss() }.accessibilityIdentifier("settings-close") }.padding(.top, 12)
                group("المظهر") {
                    pick("الوضع", [("auto", "تلقائي"), ("light", "فاتح"), ("dark", "داكن")], $prefs.theme); Divider()
                    pick("اللون", [("coral", "مرجاني"), ("blue", "أزرق"), ("green", "أخضر")], $prefs.accent)
                }
                group("الصور والملفات") {
                    pick("أعمدة الصور", [(2, "2"), (3, "3"), (4, "4"), (5, "5")], $prefs.columns); Divider()
                    flag("تشغيل الفيديو تلقائيًا", $prefs.autoplay); Divider(); flag("إظهار امتداد الملف", $prefs.extensions); Divider(); flag("الاهتزاز عند اللمس", $prefs.haptics)
                }
                group("الخلفية") { pick("طول المقطع عند البداية", [(2, "ثانيتان"), (3, "3 ثوانٍ"), (5, "5 ثوانٍ")], $prefs.clip); Divider(); flag("الحفظ في ألبوم «معرضي»", $prefs.album) }
                group("الخصوصية") {
                    flag("قفل التطبيق بـ Face ID", Binding(get: { prefs.appLock }, set: { on in Task { if await Biometrics.authenticate(on ? "تفعيل قفل التطبيق" : "إيقاف قفل التطبيق") { prefs.appLock = on } } })).disabled(!Biometrics.available); Divider()
                    flag("إخفاء المحتوى عند التبديل بين التطبيقات", $prefs.hideInSwitcher)
                }
                group("عام") {
                    Button("تراخيص المصادر المفتوحة") { notices = true }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).foregroundStyle(Theme.ink); Divider()
                    Button("إعادة الضبط") { prefs.reset() }.frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).foregroundStyle(Theme.danger)
                }
            }.padding(16)
        }
        .tint(prefs.accentColor).preferredColorScheme(prefs.scheme)
        .sheet(isPresented: $notices) { ScrollView { Text(verbatim: (try? String(contentsOf: Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt")!, encoding: .utf8)) ?? "").font(.footnote).padding(20).environment(\.layoutDirection, .leftToRight) } }
    }
    private func group<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View { VStack(alignment: .leading, spacing: 8) { Text(t).font(.subheadline).foregroundStyle(Theme.dim).padding(.horizontal, 8).padding(.top, 8); VStack(spacing: 0) { c() }.padding(.horizontal, 16).padding(.vertical, 4).card(0) } }
    private func pick<T: Hashable>(_ t: String, _ i: [(T, String)], _ b: Binding<T>) -> some View { VStack(alignment: .leading, spacing: 8) { Text(t); Segments(items: i, value: b) }.padding(.vertical, 12) }
    private func flag(_ t: String, _ b: Binding<Bool>) -> some View { Toggle(t, isOn: b).frame(minHeight: 56) }
}
