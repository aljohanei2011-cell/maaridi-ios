import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct FilesView: View {
    @EnvironmentObject private var prefs: Prefs
    @EnvironmentObject private var store: FileStore
    @EnvironmentObject private var toast: ToastCenter
    @State private var query = ""
    @State private var open: Set<URL> = []
    @State private var importing = false
    @State private var target: URL?
    @State private var naming = false
    @State private var name = ""
    @State private var preview: URL?
    @State private var vault = false
    @State private var toVault: VaultIntake?

    var body: some View {
        ZStack {
            Sky()
            ScrollView {
                VStack(spacing: 10) {
                    PageHeader(title: "الملفات") {
                        IconButton(icon: "folder.badge.plus", label: "مجلد جديد") { name = ""; naming = true }
                        IconButton(icon: "plus", label: "إضافة ملف") { target = nil; importing = true }
                    }
                    HStack(spacing: 10) { Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim); TextField("ابحث في الملفات", text: $query).submitLabel(.search) }.padding(.horizontal, 16).frame(height: 52).card(0, radius: 18)
                    Button { vault = true } label: {
                        HStack(spacing: 12) {
                            LockBadge(); VStack(alignment: .leading, spacing: 2) { Text("الخزنة الخاصة").font(.body.weight(.semibold)); Text("صور وملفات مشفّرة").font(.footnote).foregroundStyle(Theme.dim) }
                            Spacer(); Image(systemName: "chevron.forward").foregroundStyle(Theme.dim)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).card().accessibilityIdentifier("vault")
                    ForEach(folders) { folder($0) }
                    let l = store.loose.filter(match)
                    if !l.isEmpty {
                        Text("ملفات بلا مجلد").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.horizontal, 4)
                        VStack(spacing: 0) { ForEach(l) { f in row(f); if f != l.last { Divider() } } }.padding(.horizontal, 16).card(0)
                    }
                    if l.isEmpty && folders.isEmpty { EmptyNote(icon: "doc", text: query.isEmpty ? "لا توجد ملفات بعد. اضغط + لإضافة ملف من جوالك أو iCloud." : "لا يوجد ملف بهذا الاسم.") }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 110)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            if let urls = try? r.get(), !urls.isEmpty { let n = store.add(urls, to: target); toast.show(n == urls.count ? "أُضيف: \(Fmt.files(n))" : "تعذّرت إضافة بعض الملفات") }
        }
        .alert("مجلد جديد", isPresented: $naming) { TextField("اسم المجلد", text: $name); Button("إنشاء") { if store.createFolder(name) { prefs.tap() } else { toast.show("اختر اسمًا آخر للمجلد") } }; Button("إلغاء", role: .cancel) {} }
        .quickLookPreview($preview)
        .fullScreenCover(isPresented: $vault) { VaultView() }
        .sheet(item: $toVault) { VaultIntakeView(intake: $0).sheetStyle([.medium, .large]) }
    }

    private func match(_ f: FileItem) -> Bool { query.isEmpty || f.name.localizedStandardContains(query) }
    private var folders: [FolderItem] { store.folders.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.files.contains(where: match) } }

    private func folder(_ d: FolderItem) -> some View {
        let list = query.isEmpty || d.name.localizedStandardContains(query) ? d.files : d.files.filter(match), shown = open.contains(d.url) || !query.isEmpty
        return VStack(spacing: 0) {
            Button { withAnimation(.snappy) { if open.contains(d.url) { open.remove(d.url) } else { open.insert(d.url) } } } label: {
                HStack(spacing: 12) {
                    FolderIcon(pages: min(2, d.files.count))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.name).font(.body.weight(.semibold))
                        Text(d.files.isEmpty ? "فارغ" : d.files.prefix(2).map { $0.title(false) }.joined(separator: "، ")).font(.footnote).foregroundStyle(Theme.dim)
                    }.lineLimit(1)
                    Spacer(minLength: 4)
                    if !d.files.isEmpty { Text(Fmt.size(d.size)).font(.footnote).padding(.horizontal, 9).padding(.vertical, 5).overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.line) }.fixedSize() }
                    Image(systemName: "chevron.down").font(.footnote.bold()).rotationEffect(.degrees(shown ? 180 : 0))
                }
                .padding(.vertical, 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("إضافة ملف هنا", systemImage: "plus") { target = d.url; importing = true }
                Button("حذف المجلد", systemImage: "trash", role: .destructive) { if let u = store.delete(d.url) { toast.show("حُذف المجلد", undo: u) } }
            }
            if shown {
                ForEach(list) { f in Divider(); row(f) }
                if list.isEmpty { Divider(); Button("إضافة ملف هنا") { target = d.url; importing = true }.font(.subheadline.bold()).frame(height: 54) }
            }
        }
        .padding(.horizontal, 16).card(0)
    }

    private func row(_ f: FileItem) -> some View {
        HStack(spacing: 12) {
            Button { preview = f.url } label: {
                HStack(spacing: 12) {
                    Text(f.ext.isEmpty ? "ملف" : f.ext).font(.system(size: 12, weight: .semibold)).frame(width: 44, height: 44).background(Theme.fill, in: RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 2) { Text(f.title(prefs.extensions)).lineLimit(1).truncationMode(.middle); Text(Fmt.size(f.size)).font(.footnote).foregroundStyle(Theme.dim) }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu {
                ShareLink(item: f.url) { Label("مشاركة", systemImage: "square.and.arrow.up") }
                let dirs = store.folders.filter { $0.url.standardizedFileURL != f.url.deletingLastPathComponent().standardizedFileURL }
                if !dirs.isEmpty { Menu("نقل إلى") { ForEach(dirs) { d in Button(d.name, systemImage: "folder") { if let u = store.move(f.url, into: d.url) { toast.show("نُقل الملف إلى \(d.name)", undo: u) } } } } }
                Button("نقل إلى الخزنة", systemImage: "lock") { toVault = VaultIntake(files: [f.url]) }
                Button("حذف", systemImage: "trash", role: .destructive) { if let u = store.delete(f.url) { toast.show("حُذف الملف", undo: u) } }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
            .tint(Theme.ink).accessibilityLabel("خيارات \(f.name)")
        }
        .frame(minHeight: 64)
    }
}

struct FolderIcon: View {
    let pages: Int
    var body: some View {
        ZStack(alignment: .bottom) {
            ForEach(0..<pages, id: \.self) { i in RoundedRectangle(cornerRadius: 5).fill(.white).shadow(color: .black.opacity(0.2), radius: 2).frame(width: 26, height: 32).rotationEffect(.degrees(i == 0 ? 7 : -7)).offset(x: i == 0 ? 7 : -5, y: -15) }
            RoundedRectangle(cornerRadius: 11, style: .continuous).fill(LinearGradient(colors: [Color(0xB4D3EC, 0x6F97BD), Color(0x93BCDF, 0x4B7299)], startPoint: .top, endPoint: .bottom)).frame(height: 33)
        }
        .frame(width: 50, height: 50)
    }
}
