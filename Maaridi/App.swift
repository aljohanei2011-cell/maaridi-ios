import SwiftUI

@main
struct MaaridiApp: App {
    @StateObject private var prefs = Prefs()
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
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in files.reload(); cover.wake() }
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
                    .background { if tab == t { RoundedRectangle(cornerRadius: 25, style: .continuous).fill(Theme.pill) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tab-\(t.rawValue)")
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(5)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay { GlassEdge(radius: 30) }
        .shadow(color: .black.opacity(0.14), radius: 16, y: 8)
        .animation(.snappy(duration: 0.25), value: tab)
    }
}

/// Sits in its own window, so it also hides open sheets and full-screen views.
@MainActor final class Cover {
    private var window: UIWindow?
    private var locked = false
    private var asking = false

    func show(locked: Bool, _ prefs: Prefs) {
        self.locked = self.locked || locked
        if window == nil {
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
            let w = UIWindow(windowScene: scene); w.windowLevel = .alert + 1; window = w
            if prefs.theme != "auto" { w.overrideUserInterfaceStyle = prefs.theme == "dark" ? .dark : .light }
        }
        window?.rootViewController = UIHostingController(rootView: CoverView(locked: self.locked) { [weak self] in self?.wake() }.environmentObject(prefs))
        window?.isHidden = false
        if locked, UIApplication.shared.applicationState != .background { wake() }
    }
    func wake() {
        guard window != nil, !asking else { return }
        guard locked else { hide(); return }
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
