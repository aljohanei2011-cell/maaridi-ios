import QuickLook
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @State private var path: [URL] = []
    var body: some View {
        NavigationStack(path: $path) {
            FolderPage(dir: FileStore.root, isRoot: true, path: $path)
                .navigationDestination(for: URL.self) { FolderPage(dir: $0, isRoot: false, path: $path) }
        }
    }
}

private struct FolderPage: View {
    let dir: URL, isRoot: Bool
    @Binding var path: [URL]
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var store: FileStore
    @EnvironmentObject private var toast: ToastCenter
    @AppStorage("fileSort") private var sort = FileSort.name
    @AppStorage("fileGrid") private var grid = false
    @State private var entries: [Entry]?
    @State private var failed = false
    @State private var query = ""
    @State private var found: [Entry]?
    @State private var selecting = false
    @State private var picked: Set<URL> = []
    @State private var importing = false
    @State private var linking = false
    @State private var naming = false
    @State private var renaming: Entry?
    @State private var name = ""
    @State private var preview: URL?
    @State private var moving: Transfer?
    @State private var doomed: [URL]?
    @State private var share: ShareItem?
    @State private var busy = false
    @State private var vault = false
    @State private var trash = false
    @State private var toVault: VaultIntake?

    private var shown: [Entry] { FileStore.sort(found ?? entries ?? [], sort) }

    var body: some View {
        ZStack(alignment: .bottom) {
            Sky()
            ScrollView {
                VStack(spacing: 10) {
                    if isRoot { PageHeader(title: "الملفات") { actions } }
                    SearchField(text: $query)
                    if isRoot && query.isEmpty { places }
                    content
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.immediately).refreshable { store.reload() }
            if selecting { selectionBar.padding(.horizontal, 14).padding(.bottom, 84) }
            if busy { ProgressView().controlSize(.large).padding(26).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20)).frame(maxHeight: .infinity) }
        }
        .navigationTitle(isRoot ? "الملفات" : dir.lastPathComponent).navigationBarTitleDisplayMode(.inline)
        .toolbarVisibility(isRoot ? .hidden : .visible, for: .navigationBar).toolbarVisibility(.hidden, for: .tabBar)
        .toolbar { if !isRoot { ToolbarItem(placement: .topBarTrailing) { HStack(spacing: 8) { actions } } } }
        .task(id: "\(store.version)") { await load() }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces); guard !q.isEmpty else { found = nil; return }
            try? await Task.sleep(for: .milliseconds(250)); if Task.isCancelled { return }
            let d = dir, r = await Task.detached { FileStore.search(d, q) }.value; if !Task.isCancelled { found = r }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: linking ? [.folder] : [.item], allowsMultipleSelection: !linking) { r in
            guard let urls = try? r.get(), let first = urls.first else { return }
            if linking { toast.show(store.link(first) ? "أُضيف المجلد" : "تعذّر ربط هذا المجلد") }
            else { work { let n = await store.add(urls, to: dir); toast.show(n == urls.count ? "أُضيف: \(Fmt.files(n))" : "تعذّرت إضافة بعض الملفات") } }
        }
        .alert("مجلد جديد", isPresented: $naming) { TextField("اسم المجلد", text: $name); Button("إنشاء") { if store.createFolder(name, in: dir) { prefs.tap() } else { toast.show("اختر اسمًا آخر للمجلد") } }; Button("إلغاء", role: .cancel) {} }
        .alert("تغيير الاسم", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) { TextField("الاسم", text: $name); Button("حفظ") { if let e = renaming, !store.rename(e, name, keepExt: true) { toast.show("اختر اسمًا آخر") } }; Button("إلغاء", role: .cancel) {} }
        .alert("حذف نهائي؟", isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) { Button("حذف", role: .destructive) { if let d = doomed { remove(d) } }; Button("إلغاء", role: .cancel) {} } message: { Text("هذه الملفات في مجلد خارج معرضي، وحذفها من هنا يحذفها من مكانها الأصلي.") }
        .quickLookPreview($preview)
        .sheet(item: $moving) { t in FolderPicker(copy: t.copy) { to in moving = nil; work { let n = await store.transfer(t.urls, to: to, copy: t.copy); endSelection(); toast.show(n == t.urls.count ? (t.copy ? "اكتمل النسخ" : "اكتمل النقل") : "تعذّر نقل بعض العناصر") } }.sheetStyle([.large]) }
        .sheet(item: $share) { ActivityView(urls: $0.urls) }
        .fullScreenCover(isPresented: $vault) { VaultView() }
        .sheet(isPresented: $trash) { TrashView().sheetStyle([.large]) }
        .sheet(item: $toVault, onDismiss: { store.reload() }) { VaultIntakeView(intake: $0).sheetStyle([.large]) }
    }

    @ViewBuilder private var actions: some View {
        Menu {
            Button("إضافة ملف", systemImage: "doc.badge.plus") { linking = false; importing = true }
            Button("مجلد جديد", systemImage: "folder.badge.plus") { name = ""; naming = true }
            if isRoot { Button("ربط مجلد من الآيفون أو iCloud", systemImage: "link") { linking = true; importing = true } }
        } label: { MenuIcon(icon: "plus") }.accessibilityLabel("إضافة").accessibilityIdentifier("files-add")
        Menu {
            Button(selecting ? "إنهاء التحديد" : "تحديد", systemImage: "checkmark.circle") { if selecting { endSelection() } else { withAnimation(.snappy) { selecting = true } } }
            Button(grid ? "عرض كقائمة" : "عرض كشبكة", systemImage: grid ? "list.bullet" : "square.grid.2x2") { withAnimation(.snappy) { grid.toggle() } }
            Picker("الترتيب", selection: $sort) { ForEach(FileSort.allCases, id: \.self) { Text($0.title).tag($0) } }
            if isRoot { Button("المحذوفة مؤخرًا", systemImage: "trash") { trash = true } }
        } label: { MenuIcon(icon: "ellipsis") }.accessibilityLabel("خيارات العرض").accessibilityIdentifier("files-options")
    }

    @ViewBuilder private var places: some View {
        Button { vault = true } label: { RowCard(title: "الخزنة الخاصة", detail: "صور وملفات مشفّرة") { LockBadge() } }.buttonStyle(.plain).accessibilityIdentifier("vault")
        ForEach(store.places) { p in
            Button { if let u = store.resolved[p.id] { path.append(u) } else { toast.show("لم نجد هذا المجلد. أزله واربطه من جديد.") } } label: {
                RowCard(title: p.name, detail: store.resolved[p.id] == nil ? "غير متاح الآن" : "مجلد مرتبط") { Image(systemName: "externaldrive.connected.to.line.below").font(.system(size: 20)).frame(width: 50, height: 50).background(Theme.fill, in: RoundedRectangle(cornerRadius: 16)) }
            }
            .buttonStyle(.plain).contextMenu { Button("إزالة الربط", systemImage: "minus.circle", role: .destructive) { store.unlink(p) } }
        }
        Button { linking = true; importing = true } label: { Label("تصفّح مجلد من الآيفون أو iCloud", systemImage: "folder.badge.gearshape") }.buttonStyle(SoftButton()).accessibilityIdentifier("link-folder")
        if !shown.isEmpty { Text("في معرضي").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.horizontal, 4) }
    }

    @ViewBuilder private var content: some View {
        if failed { EmptyNote(icon: "exclamationmark.triangle", text: "تعذّر فتح هذا المجلد. قد يكون حُذف أو أن iCloud غير متصل.") }
        else if entries == nil { ProgressView().padding(40) }
        else if shown.isEmpty { EmptyNote(icon: "folder", text: !query.isEmpty ? "لا يوجد ملف بهذا الاسم." : isRoot ? "لا توجد ملفات بعد. اضغط + لإضافة ملف أو مجلد." : "المجلد فارغ.") }
        else if grid {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3), spacing: 14) {
                ForEach(shown) { e in
                    Button { open(e) } label: {
                        VStack(spacing: 6) {
                            FileThumb(entry: e, side: 92).frame(maxWidth: .infinity).overlay(alignment: .topTrailing) { if selecting { CheckMark(on: picked.contains(e.url)) } }
                            Text(e.title(prefs.extensions)).font(.footnote.weight(.medium)).lineLimit(2).multilineTextAlignment(.center); Text(detail(e)).font(.caption2).foregroundStyle(Theme.dim)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu { menu(e) }.accessibilityIdentifier(e.isDir ? "folder" : "file")
                }
            }.card(14)
        } else {
            LazyVStack(spacing: 0) {
                ForEach(shown) { e in
                    HStack(spacing: 4) {
                        Button { open(e) } label: {
                            HStack(spacing: 12) {
                                if selecting { Image(systemName: picked.contains(e.url) ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(picked.contains(e.url) ? AnyShapeStyle(.tint) : AnyShapeStyle(Theme.dim)) }
                                FileThumb(entry: e, side: 46)
                                VStack(alignment: .leading, spacing: 2) { Text(e.title(prefs.extensions)).fontWeight(e.isDir ? .semibold : .regular).lineLimit(1).truncationMode(.middle); Text(detail(e)).font(.footnote).foregroundStyle(Theme.dim).lineLimit(1) }
                                Spacer(minLength: 0)
                                if e.isDir { Image(systemName: "chevron.forward").font(.footnote.bold()).foregroundStyle(Theme.dim) }
                            }.frame(minHeight: 64).contentShape(Rectangle())
                        }.buttonStyle(.plain).contextMenu { menu(e) }.accessibilityIdentifier(e.isDir ? "folder" : "file").accessibilityAddTraits(picked.contains(e.url) ? .isSelected : [])
                        if !selecting { Menu { menu(e) } label: { Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle()) }.tint(Theme.ink).accessibilityLabel("خيارات \(e.name)") }
                    }
                    if e != shown.last { Divider() }
                }
            }.padding(.horizontal, 14).card(0)
        }
    }

    private func detail(_ e: Entry) -> String {
        if found != nil { let p = e.url.deletingLastPathComponent().lastPathComponent; return FileStore.path(e.url.deletingLastPathComponent()) == FileStore.path(FileStore.root) ? "معرضي" : p }
        if e.cloud { return "في iCloud" }
        return e.isDir ? (e.count == 0 ? "فارغ" : "العناصر: \(e.count)") : Fmt.size(e.size)
    }

    @ViewBuilder private func menu(_ e: Entry) -> some View {
        if !e.isDir { Button("مشاركة", systemImage: "square.and.arrow.up") { work { let u = try await FileStore.prepare(e.url); share = ShareItem(urls: [u]) } } }
        Button("تغيير الاسم", systemImage: "pencil") { name = e.isDir ? e.name : e.url.deletingPathExtension().lastPathComponent; renaming = e }
        Button("نقل", systemImage: "folder") { moving = Transfer(urls: [e.url], copy: false) }
        Button("نسخ إلى", systemImage: "doc.on.doc") { moving = Transfer(urls: [e.url], copy: true) }
        if !e.isDir && FileStore.owns(e.url) { Button("نقل إلى الخزنة", systemImage: "lock") { toVault = VaultIntake(files: [e.url]) } }
        Button("حذف", systemImage: "trash", role: .destructive) { ask([e.url]) }
    }

    private var selectionBar: some View {
        let list = shown.filter { picked.contains($0.url) }
        return HStack(spacing: 8) {
            Text(list.isEmpty ? "اختر العناصر" : "المحدد: \(list.count)").font(.subheadline.weight(.semibold)); Spacer()
            IconButton(icon: "square.and.arrow.up", label: "مشاركة المحدد") { let f = list.filter { !$0.isDir }.map(\.url); if !f.isEmpty { work { for u in f { _ = try await FileStore.prepare(u) }; share = ShareItem(urls: f) } } }
            IconButton(icon: "folder", label: "نقل المحدد") { if !list.isEmpty { moving = Transfer(urls: list.map(\.url), copy: false) } }
            IconButton(icon: "trash", label: "حذف المحدد") { if !list.isEmpty { ask(list.map(\.url)) } }
            IconButton(icon: "xmark", label: "إنهاء التحديد") { endSelection() }
        }.padding(.horizontal, 14).frame(height: 66).background(BarFill(radius: 26))
    }

    private func load() async {
        let d = dir; do { entries = try await Task.detached { try FileStore.list(d) }.value; failed = false } catch { failed = true }
    }
    private func open(_ e: Entry) {
        if selecting { if picked.contains(e.url) { picked.remove(e.url) } else { picked.insert(e.url) }; prefs.tap(); return }
        if e.isDir { path.append(e.url) } else { work { preview = try await FileStore.prepare(e.url) } }
    }
    private func ask(_ u: [URL]) { if u.allSatisfy(FileStore.owns) { remove(u) } else { doomed = u } }
    private func remove(_ u: [URL]) { work { let r = await store.delete(u); endSelection(); toast.show(r.removed < u.count ? "تعذّر حذف بعض العناصر" : r.undo == nil ? "حُذف نهائيًا" : "نُقل إلى المحذوفة مؤخرًا", undo: r.undo) } }
    private func endSelection() { withAnimation(.snappy) { selecting = false; picked = [] } }
    private func work(_ f: @escaping () async throws -> Void) { busy = true; Task { do { try await f() } catch { toast.show("تعذّر فتح الملف. تحقق من اتصال iCloud.") }; busy = false } }
}

private struct Transfer: Identifiable { let id = UUID(); let urls: [URL]; let copy: Bool }

struct MenuIcon: View { let icon: String; var body: some View { Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(width: 44, height: 44).foregroundStyle(Theme.ink).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous)).overlay { GlassEdge(radius: 16) } } }

struct SearchField: View {
    @Binding var text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim)
            TextField("", text: $text, prompt: Text("ابحث في الملفات").foregroundStyle(Theme.dim)).submitLabel(.search).accessibilityIdentifier("file-search")
            if !text.isEmpty { Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.dim).frame(width: 36, height: 44) }.accessibilityLabel("مسح البحث") }
        }.padding(.horizontal, 16).frame(height: 50).card(0, radius: 18)
    }
}

struct RowCard<Icon: View>: View {
    let title: String, detail: String
    @ViewBuilder var icon: Icon
    var body: some View {
        HStack(spacing: 12) { icon; VStack(alignment: .leading, spacing: 2) { Text(title).font(.body.weight(.semibold)).lineLimit(1); Text(detail).font(.footnote).foregroundStyle(Theme.dim) }; Spacer(); Image(systemName: "chevron.forward").foregroundStyle(Theme.dim) }.contentShape(Rectangle()).card(14)
    }
}

struct FileThumb: View {
    let entry: Entry, side: CGFloat
    @State private var image: UIImage?
    var body: some View {
        Group {
            if entry.isDir { FolderIcon(pages: min(2, entry.count)).scaleEffect(side / 54) }
            else if let image { Image(uiImage: image).resizable().scaledToFill().frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * 0.26, style: .continuous)).overlay { RoundedRectangle(cornerRadius: side * 0.26, style: .continuous).strokeBorder(Theme.line) } }
            else { Text(entry.cloud ? "☁︎" : entry.ext.isEmpty ? "ملف" : entry.ext).font(.system(size: max(12, side * 0.2), weight: .semibold)).frame(width: side, height: side).background(Theme.fill, in: RoundedRectangle(cornerRadius: side * 0.3, style: .continuous)) }
        }
        .frame(width: side, height: side)
        .task(id: entry) {
            guard !entry.isDir, !entry.cloud, entry.ext != "TXT" else { return }
            let r = QLThumbnailGenerator.Request(fileAt: entry.url, size: CGSize(width: side, height: side), scale: 3, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).uiImage
        }
    }
}

struct FolderIcon: View {
    let pages: Int
    var body: some View {
        ZStack(alignment: .bottom) {
            ForEach(0..<pages, id: \.self) { i in RoundedRectangle(cornerRadius: 5).fill(.white).shadow(color: .black.opacity(0.2), radius: 2).frame(width: 26, height: 32).rotationEffect(.degrees(i == 0 ? 7 : -7)).offset(x: i == 0 ? 7 : -5, y: -15) }
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LinearGradient(colors: [Color(0xB4D3EC, 0x6F97BD), Color(0x93BCDF, 0x4B7299)], startPoint: .top, endPoint: .bottom)).frame(height: 33)
        }.frame(width: 50, height: 50)
    }
}

/// Choose where to move or copy: the app's folder or any linked folder.
private struct FolderPicker: View {
    let copy: Bool; let pick: (URL) -> Void
    @EnvironmentObject private var store: FileStore
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    NavigationLink(value: FileStore.root) { RowCard(title: "معرضي", detail: "مجلد التطبيق") { FolderIcon(pages: 2) } }.accessibilityIdentifier("pick-root")
                    ForEach(store.places) { p in if let u = store.resolved[p.id] { NavigationLink(value: u) { RowCard(title: p.name, detail: "مجلد مرتبط") { FolderIcon(pages: 1) } } } }
                }.buttonStyle(.plain).padding(16)
            }
            .navigationTitle(copy ? "نسخ إلى" : "نقل إلى").navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: URL.self) { FolderChoice(dir: $0, copy: copy, pick: pick) }.background { Sky() }
        }
    }
}
private struct FolderChoice: View {
    let dir: URL, copy: Bool; let pick: (URL) -> Void
    @State private var dirs: [Entry] = []
    var body: some View {
        ScrollView { VStack(spacing: 10) { ForEach(dirs) { d in NavigationLink(value: d.url) { RowCard(title: d.name, detail: "العناصر: \(d.count)") { FolderIcon(pages: min(2, d.count)) } }.accessibilityIdentifier("pick-folder") }; if dirs.isEmpty { EmptyNote(icon: "folder", text: "لا توجد مجلدات هنا.") } }.buttonStyle(.plain).padding(16) }
            .safeAreaInset(edge: .bottom) { Button(copy ? "نسخ إلى هنا" : "نقل إلى هنا") { pick(dir) }.buttonStyle(MainButton()).padding(16).accessibilityIdentifier("pick-here") }
            .navigationTitle(FileStore.path(dir) == FileStore.path(FileStore.root) ? "معرضي" : dir.lastPathComponent).background { Sky() }
            .task { let d = dir; dirs = FileStore.sort((try? await Task.detached { try FileStore.list(d) }.value)?.filter(\.isDir) ?? [], .name) }
    }
}

private struct TrashView: View {
    @EnvironmentObject private var store: FileStore
    @Environment(\.dismiss) private var dismiss
    @State private var sure = false
    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                PageHeader(title: "المحذوفة مؤخرًا") { IconButton(icon: "xmark", label: "إغلاق") { dismiss() } }.padding(.top, 12)
                if store.trash.isEmpty { EmptyNote(icon: "trash", text: "لا توجد ملفات محذوفة.") } else {
                    Text("تُحذف نهائيًا بعد 30 يومًا.").font(.footnote).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: 0) { ForEach(store.trash) { t in
                        HStack { VStack(alignment: .leading, spacing: 2) { Text(t.name).lineLimit(1); Text(Fmt.day(t.date)).font(.footnote).foregroundStyle(Theme.dim) }; Spacer(); Button("استرجاع") { store.restore(t) }.font(.subheadline.bold()).frame(minHeight: 44).accessibilityIdentifier("untrash") }.frame(minHeight: 60)
                        if t != store.trash.last { Divider() }
                    } }.padding(.horizontal, 16).card(0)
                    Button("حذف الكل نهائيًا", role: .destructive) { sure = true }.foregroundStyle(Theme.danger).frame(minHeight: 50)
                }
            }.padding(16)
        }
        .alert("حذف كل الملفات نهائيًا؟", isPresented: $sure) { Button("حذف", role: .destructive) { store.erase(store.trash) }; Button("إلغاء", role: .cancel) {} }
    }
}
