import SwiftUI

@main
struct MaaridiApp: App {
    @StateObject private var prefs = Prefs()
    init() { SelfTest.seed() }
    @StateObject private var photos = PhotoLibrary()
    @StateObject private var files = FileStore()
    @StateObject private var walls = WallpaperStore()
    @StateObject private var vault = VaultStore()
    @StateObject private var toast = ToastCenter()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(prefs).environmentObject(photos).environmentObject(files)
                .environmentObject(walls).environmentObject(vault).environmentObject(toast)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Fmt.locale)
                .tint(prefs.accentColor)
                .preferredColorScheme(prefs.scheme)
                .task { await SelfTest.runIfAsked() }
        }
    }
}

enum AppTab: String, CaseIterable {
    case home, photos, walls, files
    var title: String { ["home": "الرئيسية", "photos": "الصور", "walls": "الخلفيات", "files": "الملفات"][rawValue]! }
    var icon: String { ["home": "house", "photos": "photo.on.rectangle", "walls": "platter.filled.bottom.iphone", "files": "folder"][rawValue]! }
}

struct RootView: View {
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var photos: PhotoLibrary
    @EnvironmentObject private var files: FileStore
    @EnvironmentObject private var vault: VaultStore
    @EnvironmentObject private var toast: ToastCenter
    @State private var tab = AppTab.home
    @Namespace private var ns
    @State private var selecting = false
    @State private var cover = Cover()

    var body: some View {
        ZStack {
            Sky()
            TabView(selection: $tab) {
                HomeView(tab: $tab).tag(AppTab.home).toolbarVisibility(.hidden, for: .tabBar)
                PhotosView(selecting: $selecting).tag(AppTab.photos).toolbarVisibility(.hidden, for: .tabBar)
                WallpapersView().tag(AppTab.walls).toolbarVisibility(.hidden, for: .tabBar)
                FilesView().tag(AppTab.files).toolbarVisibility(.hidden, for: .tabBar)
            }
            VStack { Spacer(); LinearGradient(colors: [Color(0xF3F5F4, 0x142238, lightAlpha: 0, darkAlpha: 0), Color(0xF3F5F4, 0x142238)], startPoint: .top, endPoint: .bottom).frame(height: 110) }.ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 10) {
                Spacer()
                ToastView()
                if !selecting { bar }
            }
            .padding(.horizontal, 14).padding(.bottom, 4)
            .ignoresSafeArea(.keyboard)
        }
        .onAppear { if prefs.appLock { cover.show(locked: true, prefs) } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            vault.lock(); if prefs.appLock || prefs.hideInSwitcher { cover.show(locked: prefs.appLock, prefs) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            if prefs.hideInSwitcher && SystemPrompt.active == 0 { cover.show(locked: false, prefs) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in cover.wake(auto: true) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in files.reload() }
        .onOpenURL { u in
            guard u.isFileURL else { return }
            Task {
                let n = await files.add([u]); tab = .files; toast.show(n == 1 ? "أُضيف الملف إلى معرضي" : "تعذّرت إضافة الملف")
                let inbox = FileStore.root.appendingPathComponent("Inbox"); if n == 1, FileStore.path(u).hasPrefix(FileStore.path(inbox) + "/") { try? FileManager.default.removeItem(at: u) }
            }
        }
        .onChange(of: tab) { prefs.tap() }
    }

    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon).font(.system(size: 19, weight: .medium)).frame(height: 22)
                        Text(t.title).font(.system(size: 13, weight: tab == t ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity).frame(height: 60)
                    .foregroundStyle(tab == t ? Theme.pillText : Theme.dim)
                    .background { if tab == t { RoundedRectangle(cornerRadius: 25, style: .continuous).fill(Theme.pill).matchedGeometryEffect(id: "pill", in: ns) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab-\(t.rawValue)")
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(5)
        .background(BarFill())
        .animation(.snappy(duration: 0.25), value: tab)
    }
}

/// Sits in its own window, so it also hides open sheets and full-screen views.
@MainActor final class Cover {
    private var window: UIWindow?
    private var locked = false
    private var asking = false
    private var autoAsk = false

    func show(locked: Bool, _ prefs: Prefs) {
        if locked { self.locked = true; autoAsk = true }
        if window == nil {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            let w = UIWindow(windowScene: scene); w.windowLevel = .alert + 1; window = w
            if prefs.theme != "auto" { w.overrideUserInterfaceStyle = prefs.theme == "dark" ? .dark : .light }
        }
        window?.rootViewController = UIHostingController(rootView: CoverView(locked: self.locked) { [weak self] in self?.wake(auto: false) }.environmentObject(prefs))
        window?.isHidden = false
        if locked, UIApplication.shared.applicationState == .active { wake(auto: true) }
    }
    /// Asks by itself once per return to the app; after a cancel the button asks again.
    func wake(auto: Bool) {
        guard window != nil, !asking else { return }
        guard locked, !Biometrics.noPasscode else { locked = false; hide(); return }
        if auto { guard autoAsk else { return }; autoAsk = false }
        asking = true
        Task { let ok = await Biometrics.authenticate("فتح معرضي"); asking = false; if ok { locked = false; hide() } }
    }
    private func hide() { window?.isHidden = true; window = nil }
}

private struct CoverView: View {
    let locked: Bool
    let open: () -> Void
    var body: some View {
        ZStack {
            Sky()
            VStack(spacing: 18) {
                LockBadge(size: 72)
                Text("معرضي").font(.title.weight(.semibold))
                if locked { Button("فتح التطبيق", action: open).buttonStyle(MainButton()).frame(width: 220) }
            }
        }
        .environment(\.layoutDirection, .rightToLeft)
    }
}
